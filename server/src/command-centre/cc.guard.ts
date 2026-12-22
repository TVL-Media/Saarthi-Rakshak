import {
  CanActivate,
  ExecutionContext,
  ForbiddenException,
  Inject,
  Injectable,
  NotFoundException,
  SetMetadata,
  UnsupportedMediaTypeException,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import { header, requestMeta, requestPath, type HttpRequest } from '../common/http';
import { ENV } from '../config/env.module';
import type { Env } from '../config/env.schema';
import { DatabaseService } from '../database/database.module';
import type { CcRole } from '../database/types';
import { DEFAULT_SETTINGS } from '../settings/default-settings';
import { CcAuditService } from './cc-audit.service';
import { CcAuthService } from './cc-auth.service';
import { CC_COOKIE, type AuthedOperator } from './cc';

export interface CcRequest extends HttpRequest {
  operator?: AuthedOperator;
}

const CC_PUBLIC = 'cc:public';
const CC_ROLES_KEY = 'cc:roles';
const CC_PASSIVE = 'cc:passive';
const CC_STAGES = 'cc:stages';
const SAFE = new Set(['GET', 'HEAD', 'OPTIONS']);

/** No session needed (only the login route). */
export const CcPublic = () => SetMetadata(CC_PUBLIC, true);
/** Which roles may call the route. Checked on the server. Default: any operator. */
export const CcRoles = (...roles: CcRole[]) => SetMetadata(CC_ROLES_KEY, roles);
/** A background refresh: it does not keep an idle session alive. */
export const CcPassive = () => SetMetadata(CC_PASSIVE, true);
/** Allow a session that still has to change its temporary password. */
export const CcAllowPasswordChange = () => SetMetadata(CC_STAGES, ['change_password', 'full']);

function cookieValue(raw: string | undefined, name: string): string | undefined {
  for (const part of (raw ?? '').split(';')) {
    const i = part.indexOf('=');
    if (i !== -1 && part.slice(0, i).trim() === name) return part.slice(i + 1).trim();
  }
  return undefined;
}

/**
 * Every /cc route: the Command Centre switch must be on, changes must come from the Command Centre
 * website's own address (and be JSON), a finished login is needed, and the role is checked here.
 */
@Injectable()
export class CcGuard implements CanActivate {
  constructor(
    private readonly reflector: Reflector,
    private readonly auth: CcAuthService,
    private readonly audit: CcAuditService,
    private readonly database: DatabaseService,
    @Inject(ENV) private readonly env: Env,
  ) {}

  /** The on/off switch, remembered for 15 seconds so it is not read from the database on every call. */
  private switchCache: { at: number; on: boolean } | null = null;

  private async featureOn(): Promise<boolean> {
    if (this.switchCache && Date.now() - this.switchCache.at < 15_000) return this.switchCache.on;
    const sw = await this.database.db
      .selectFrom('settings')
      .select('value')
      .where('key', '=', 'feature.command_centre')
      .executeTakeFirst();
    const on =
      (typeof sw?.value === 'number'
        ? sw.value
        : DEFAULT_SETTINGS['feature.command_centre'].value) >= 1;
    this.switchCache = { at: Date.now(), on };
    return on;
  }

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const req = context.switchToHttp().getRequest<HttpRequest & CcRequest>();
    const path = requestPath(req);
    if (path !== '/cc' && !path.startsWith('/cc/')) return true;
    const targets = [context.getHandler(), context.getClass()];

    const on = await this.featureOn();
    if (!on) throw new NotFoundException('Not available yet.');

    if (!SAFE.has(req.method)) {
      if (header(req, 'origin') !== this.env.COMMAND_CENTRE_ORIGIN) {
        throw new ForbiddenException('Request origin not allowed');
      }
      const hasBody =
        Number(header(req, 'content-length') ?? 0) > 0 ||
        header(req, 'transfer-encoding') !== undefined;
      if (hasBody && !header(req, 'content-type')?.startsWith('application/json')) {
        throw new UnsupportedMediaTypeException('Send JSON');
      }
    }
    if (this.reflector.getAllAndOverride<boolean>(CC_PUBLIC, targets)) return true;

    const token = cookieValue(header(req, 'cookie'), CC_COOKIE);
    if (!token) throw this.auth.noSession();
    const passive = this.reflector.getAllAndOverride<boolean>(CC_PASSIVE, targets) ?? false;
    const operator = await this.auth.authenticate(token, !passive);

    const stages = this.reflector.getAllAndOverride<string[]>(CC_STAGES, targets) ?? ['full'];
    if (!stages.includes(operator.stage)) {
      throw this.auth.noSession('password_change_required');
    }
    const roles = this.reflector.getAllAndOverride<CcRole[]>(CC_ROLES_KEY, targets);
    if (roles && !roles.includes(operator.role)) {
      await this.audit.record(
        {
          operatorId: operator.id,
          loginId: operator.loginId,
          action: 'cc_auth.access_denied',
          reason: `${req.method} ${path}`,
        },
        requestMeta(req),
      );
      throw new ForbiddenException('Your role does not allow this');
    }
    req.operator = operator;
    return true;
  }
}
