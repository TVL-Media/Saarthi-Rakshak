import {
  Body,
  ConflictException,
  Controller,
  Get,
  HttpCode,
  NotFoundException,
  Param,
  ParseUUIDPipe,
  Post,
  Req,
} from '@nestjs/common';
import { z } from 'zod';
import { AuditService } from '../audit/audit.service';
import { NoAudit, Roles } from '../auth/auth.decorators';
import { generateTemporaryPassword, hashPassword } from '../auth/password';
import { parseBody, requestMeta, type HttpRequest } from '../common/http';
import { DatabaseService } from '../database/database.module';
import { CC_ROLES, CC_TEMP_PASSWORD_HOURS, loginIdSchema, nameSchema } from './cc';

const createBody = z.object({
  loginId: loginIdSchema,
  name: nameSchema,
  role: z.enum(CC_ROLES),
});

/**
 * Super Admin only: who may sign in to the Command Centre website. Operators get a login ID and
 * a one-time temporary password (shown once, stored only as a hash, valid 24 hours, must be
 * changed at first sign-in). Every change is written to the admin audit log.
 */
@Roles('super_admin')
@NoAudit()
@Controller('admin/command-centre')
export class CcAdminController {
  constructor(
    private readonly database: DatabaseService,
    private readonly audit: AuditService,
  ) {}

  private log(req: HttpRequest, action: string, id: string, reason?: string) {
    return this.audit.record(
      {
        action,
        admin_id: req.admin!.id,
        session_id: req.admin!.sessionId,
        target_type: 'cc_operator',
        target_id: id,
        reason: reason ?? null,
      },
      requestMeta(req),
    );
  }

  @Get('operators')
  async list(@Req() req: HttpRequest) {
    const rows = await this.database.db
      .selectFrom('cc_operators')
      .select([
        'id',
        'login_id',
        'name',
        'role',
        'region',
        'status',
        'last_login_at',
        'locked_until',
        'must_change_password',
        'created_at',
      ])
      .orderBy('status')
      .orderBy('created_at')
      .execute();
    await this.audit.record(
      { action: 'cc_operators.viewed', admin_id: req.admin!.id, session_id: req.admin!.sessionId },
      requestMeta(req),
    );
    return rows.map((r) => ({
      id: r.id,
      loginId: r.login_id,
      name: r.name,
      role: r.role,
      region: r.region,
      disabled: r.status === 'disabled',
      locked: r.locked_until !== null && r.locked_until.getTime() > Date.now(),
      lastLoginAt: r.last_login_at,
      mustChangePassword: r.must_change_password,
      createdAt: r.created_at,
    }));
  }

  @Post('operators')
  async create(@Body() body: unknown, @Req() req: HttpRequest) {
    const input = parseBody(createBody, body);
    const temporaryPassword = generateTemporaryPassword();
    const hash = await hashPassword(temporaryPassword);
    const expiresAt = new Date(Date.now() + CC_TEMP_PASSWORD_HOURS * 3600_000);
    try {
      const row = await this.database.db
        .insertInto('cc_operators')
        .values({
          login_id: input.loginId,
          name: input.name,
          role: input.role,
          password_hash: hash,
          must_change_password: true,
          password_expires_at: expiresAt,
          created_by: req.admin!.id,
        })
        .returning('id')
        .executeTakeFirstOrThrow();
      await this.log(req, 'cc_operator.created', row.id, input.role);
      return { id: row.id, loginId: input.loginId, temporaryPassword, expiresAt };
    } catch (err) {
      if ((err as { code?: string }).code === '23505') {
        throw new ConflictException('This login ID is already used');
      }
      throw err;
    }
  }

  @Post('operators/:id/reset-password')
  @HttpCode(200)
  async reset(@Param('id', new ParseUUIDPipe()) id: string, @Req() req: HttpRequest) {
    const temporaryPassword = generateTemporaryPassword();
    const hash = await hashPassword(temporaryPassword);
    const expiresAt = new Date(Date.now() + CC_TEMP_PASSWORD_HOURS * 3600_000);
    const done = await this.database.db.transaction().execute(async (trx) => {
      const row = await trx
        .updateTable('cc_operators')
        .set({
          password_hash: hash,
          must_change_password: true,
          password_expires_at: expiresAt,
          failed_attempts: 0,
          locked_until: null,
          updated_at: new Date(),
        })
        .where('id', '=', id)
        .returning('id')
        .executeTakeFirst();
      if (!row) return false;
      await trx
        .updateTable('cc_sessions')
        .set({ revoked_at: new Date() })
        .where('operator_id', '=', id)
        .where('revoked_at', 'is', null)
        .execute();
      return true;
    });
    if (!done) throw new NotFoundException('Operator not found');
    await this.log(req, 'cc_operator.password_reset', id);
    return { temporaryPassword, expiresAt };
  }

  @Post('operators/:id/disable')
  @HttpCode(204)
  async disable(
    @Param('id', new ParseUUIDPipe()) id: string,
    @Req() req: HttpRequest,
  ): Promise<void> {
    await this.setStatus(id, 'disabled');
    await this.log(req, 'cc_operator.disabled', id);
  }

  @Post('operators/:id/enable')
  @HttpCode(204)
  async enable(
    @Param('id', new ParseUUIDPipe()) id: string,
    @Req() req: HttpRequest,
  ): Promise<void> {
    await this.setStatus(id, 'active');
    await this.log(req, 'cc_operator.enabled', id);
  }

  @Post('operators/:id/role')
  @HttpCode(204)
  async role(
    @Param('id', new ParseUUIDPipe()) id: string,
    @Body() body: unknown,
    @Req() req: HttpRequest,
  ): Promise<void> {
    const { role } = parseBody(z.object({ role: z.enum(CC_ROLES) }), body);
    const row = await this.database.db
      .updateTable('cc_operators')
      .set({ role, updated_at: new Date() })
      .where('id', '=', id)
      .returning('id')
      .executeTakeFirst();
    if (!row) throw new NotFoundException('Operator not found');
    await this.log(req, 'cc_operator.role_changed', id, role);
  }

  private async setStatus(id: string, status: 'active' | 'disabled'): Promise<void> {
    await this.database.db.transaction().execute(async (trx) => {
      const row = await trx
        .updateTable('cc_operators')
        .set({ status, updated_at: new Date() })
        .where('id', '=', id)
        .returning('id')
        .executeTakeFirst();
      if (!row) throw new NotFoundException('Operator not found');
      if (status === 'disabled') {
        await trx
          .updateTable('cc_sessions')
          .set({ revoked_at: new Date() })
          .where('operator_id', '=', id)
          .where('revoked_at', 'is', null)
          .execute();
      }
    });
  }

  /** What operators did (the Command Centre audit log), newest first. */
  @Get('activity')
  async activity(@Req() req: HttpRequest) {
    const rows = await this.database.db
      .selectFrom('cc_audit_log as a')
      .leftJoin('cc_operators as o', 'o.id', 'a.operator_id')
      .select([
        'a.id',
        'a.action',
        'a.target_type',
        'a.target_id',
        'a.reason',
        'a.login_id',
        'a.created_at',
        'o.name as operator',
      ])
      .orderBy('a.id', 'desc')
      .limit(200)
      .execute();
    await this.audit.record(
      { action: 'cc_activity.viewed', admin_id: req.admin!.id, session_id: req.admin!.sessionId },
      requestMeta(req),
    );
    return rows;
  }
}
