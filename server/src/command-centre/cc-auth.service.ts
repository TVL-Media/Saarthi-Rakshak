import {
  BadRequestException,
  HttpException,
  HttpStatus,
  Injectable,
  Logger,
  UnauthorizedException,
} from '@nestjs/common';
import { hashPassword, verifyPassword } from '../auth/password';
import type { RequestMeta } from '../common/http';
import { DatabaseService } from '../database/database.module';
import { RedisService } from '../redis/redis.module';
import { CcAuditService } from './cc-audit.service';
import {
  CC_IDLE_MINUTES,
  CC_LOCKOUT_FAILURES,
  CC_LOCKOUT_MINUTES,
  CC_LOGIN_FAILED,
  CC_SESSION_MAX_HOURS,
  ccPasswordProblem,
  hashToken,
  newToken,
  type AuthedOperator,
} from './cc';

const IP_LIMIT = 20;
const IP_WINDOW_SECONDS = 15 * 60;
// Checked when the login ID does not exist, so a wrong ID and a wrong password take equally long.
const DUMMY_HASH =
  'scrypt$65536$8$2$AAAAAAAAAAAAAAAAAAAAAA==$' + Buffer.alloc(64).toString('base64');

const ended = (reason: string) =>
  new UnauthorizedException({
    statusCode: 401,
    message: 'Not logged in, or the session has ended',
    reason,
  });

@Injectable()
export class CcAuthService {
  private readonly logger = new Logger(CcAuthService.name);

  constructor(
    private readonly database: DatabaseService,
    private readonly redis: RedisService,
    private readonly audit: CcAuditService,
  ) {}

  noSession(reason = 'no_session'): UnauthorizedException {
    return ended(reason);
  }

  private async limitIp(ip: string | null): Promise<void> {
    if (!ip) return;
    try {
      const key = `ratelimit:cc-login:${ip}`;
      const n = await this.redis.client.incr(key);
      if (n === 1) await this.redis.client.expire(key, IP_WINDOW_SECONDS);
      if (n > IP_LIMIT) {
        throw new HttpException(
          'Too many attempts. Try again later.',
          HttpStatus.TOO_MANY_REQUESTS,
        );
      }
    } catch (err) {
      if (err instanceof HttpException) throw err;
      this.logger.error(`Rate limit check skipped: ${(err as Error).message}`);
    }
  }

  async login(
    loginId: string,
    password: string,
    meta: RequestMeta,
  ): Promise<{ token: string; maxAgeSeconds: number; mustChangePassword: boolean }> {
    await this.limitIp(meta.ip);
    const db = this.database.db;
    const op = await db
      .selectFrom('cc_operators')
      .selectAll()
      .where('login_id', '=', loginId)
      .executeTakeFirst();

    const refuse = async (action: string, id?: string): Promise<never> => {
      await this.audit.record({ operatorId: id ?? null, loginId, action }, meta);
      throw new UnauthorizedException(CC_LOGIN_FAILED);
    };

    if (!op) {
      await verifyPassword(password, DUMMY_HASH);
      return refuse('cc_auth.login_failed');
    }
    if (op.status !== 'active') return refuse('cc_auth.login_refused', op.id);
    if (op.locked_until && op.locked_until.getTime() > Date.now()) {
      return refuse('cc_auth.login_refused', op.id);
    }

    if (!(await verifyPassword(password, op.password_hash))) {
      const failures = op.failed_attempts + 1;
      const lock = failures >= CC_LOCKOUT_FAILURES;
      await db
        .updateTable('cc_operators')
        .set({
          failed_attempts: lock ? 0 : failures,
          locked_until: lock ? new Date(Date.now() + CC_LOCKOUT_MINUTES * 60_000) : null,
          updated_at: new Date(),
        })
        .where('id', '=', op.id)
        .execute();
      return refuse(lock ? 'cc_auth.locked' : 'cc_auth.login_failed', op.id);
    }

    if (
      op.must_change_password &&
      op.password_expires_at &&
      op.password_expires_at.getTime() < Date.now()
    ) {
      return refuse('cc_auth.temporary_password_expired', op.id);
    }

    const stage = op.must_change_password ? 'change_password' : 'full';
    const token = newToken();
    const maxAgeSeconds = (stage === 'full' ? CC_SESSION_MAX_HOURS * 60 : 10) * 60;
    await db.transaction().execute(async (trx) => {
      await trx
        .updateTable('cc_operators')
        .set({ failed_attempts: 0, locked_until: null, last_login_at: new Date() })
        .where('id', '=', op.id)
        .execute();
      await trx
        .insertInto('cc_sessions')
        .values({
          operator_id: op.id,
          token_hash: hashToken(token),
          stage,
          ip: meta.ip,
          user_agent: meta.userAgent,
          expires_at: new Date(Date.now() + maxAgeSeconds * 1000),
        })
        .execute();
    });
    await this.audit.record(
      { operatorId: op.id, loginId, action: 'cc_auth.login_succeeded' },
      meta,
    );
    return { token, maxAgeSeconds, mustChangePassword: op.must_change_password };
  }

  /** Checks the cookie token. `touch` renews the idle timer (background refreshes do not). */
  async authenticate(token: string, touch: boolean): Promise<AuthedOperator> {
    const db = this.database.db;
    const row = await db
      .selectFrom('cc_sessions as s')
      .innerJoin('cc_operators as o', 'o.id', 's.operator_id')
      .select([
        's.id as session_id',
        's.stage',
        's.last_seen_at',
        's.expires_at',
        's.revoked_at',
        'o.id',
        'o.login_id',
        'o.name',
        'o.role',
        'o.region',
        'o.status',
      ])
      .where('s.token_hash', '=', hashToken(token))
      .executeTakeFirst();
    if (!row || row.revoked_at || row.status !== 'active') throw ended('ended');
    const now = Date.now();
    if (new Date(row.expires_at).getTime() <= now) throw ended('expired');
    if (new Date(row.last_seen_at).getTime() < now - CC_IDLE_MINUTES * 60_000) throw ended('idle');
    if (touch) {
      await db
        .updateTable('cc_sessions')
        .set({ last_seen_at: new Date() })
        .where('id', '=', row.session_id)
        .execute();
    }
    return {
      id: row.id,
      loginId: row.login_id,
      name: row.name,
      role: row.role,
      region: row.region,
      sessionId: row.session_id,
      stage: row.stage,
    };
  }

  async changePassword(
    op: AuthedOperator,
    currentPassword: string,
    newPassword: string,
    meta: RequestMeta,
  ): Promise<void> {
    const row = await this.database.db
      .selectFrom('cc_operators')
      .select(['password_hash'])
      .where('id', '=', op.id)
      .executeTakeFirstOrThrow();
    if (!(await verifyPassword(currentPassword, row.password_hash))) {
      throw new BadRequestException('Current password is not correct');
    }
    const problem = ccPasswordProblem(newPassword, op.loginId);
    if (problem) throw new BadRequestException(problem);
    if (newPassword === currentPassword) {
      throw new BadRequestException('Choose a password you have not used before');
    }
    const hash = await hashPassword(newPassword);
    await this.database.db.transaction().execute(async (trx) => {
      await trx
        .updateTable('cc_operators')
        .set({
          password_hash: hash,
          must_change_password: false,
          password_expires_at: null,
          updated_at: new Date(),
        })
        .where('id', '=', op.id)
        .execute();
      // Every other session ends; this one becomes a full session.
      await trx
        .updateTable('cc_sessions')
        .set({ revoked_at: new Date() })
        .where('operator_id', '=', op.id)
        .where('id', '<>', op.sessionId)
        .where('revoked_at', 'is', null)
        .execute();
      await trx
        .updateTable('cc_sessions')
        .set({
          stage: 'full',
          expires_at: new Date(Date.now() + CC_SESSION_MAX_HOURS * 3600_000),
        })
        .where('id', '=', op.sessionId)
        .execute();
    });
    await this.audit.record(
      { operatorId: op.id, loginId: op.loginId, action: 'cc_auth.password_changed' },
      meta,
    );
  }

  async logout(op: AuthedOperator, meta: RequestMeta): Promise<void> {
    await this.database.db
      .updateTable('cc_sessions')
      .set({ revoked_at: new Date() })
      .where('id', '=', op.sessionId)
      .execute();
    await this.audit.record(
      { operatorId: op.id, loginId: op.loginId, action: 'cc_auth.logout' },
      meta,
    );
  }
}
