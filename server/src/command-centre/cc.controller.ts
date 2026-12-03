import {
  Body,
  Controller,
  Get,
  HttpCode,
  Param,
  ParseUUIDPipe,
  Post,
  Query,
  Req,
  Res,
} from '@nestjs/common';
import { z } from 'zod';
import { parseBody, requestMeta, type HttpResponse } from '../common/http';
import { CcAuditService } from './cc-audit.service';
import { CcAuthService } from './cc-auth.service';
import { CcCasesService } from './cc-cases.service';
import { CcOpsService } from './cc-ops.service';
import { CC_OUTCOMES, ccCookie, loginIdSchema } from './cc';
import { CcAllowPasswordChange, CcPassive, CcPublic, CcRoles, type CcRequest } from './cc.guard';
import { DatabaseService } from '../database/database.module';
import { sql } from 'kysely';

const loginBody = z.object({
  loginId: loginIdSchema.or(z.string().max(0)),
  password: z.string().min(1).max(200),
});
const passwordBody = z.object({
  currentPassword: z.string().min(1).max(200),
  newPassword: z.string().max(200),
});
const noteBody = z.object({ body: z.string().trim().min(2, { error: 'Write a note' }).max(2000) });
const closeBody = z.object({
  outcome: z.enum(CC_OUTCOMES),
  summary: z.string().trim().min(5, { error: 'Write a short closing summary' }).max(2000),
});
const reopenBody = z.object({
  reason: z.string().trim().min(5, { error: 'Give a reason to reopen' }).max(1000),
});
const handoverBody = z.object({
  note: z.string().trim().min(5, { error: 'Write a handover note for the next shift' }).max(3000),
});
const queueQuery = z.object({
  view: z.enum(['open', 'closed']).default('open'),
  refresh: z.enum(['1']).optional(),
});

/**
 * The Command Centre website's API. Everything is checked by CcGuard (switch, origin, login,
 * role). Opening a screen or a case is written to the Command Centre audit log by the server;
 * the 5-second background refreshes (?refresh=1) are not.
 */
@Controller('cc')
export class CcController {
  constructor(
    private readonly auth: CcAuthService,
    private readonly cases: CcCasesService,
    private readonly ops: CcOpsService,
    private readonly audit: CcAuditService,
    private readonly database: DatabaseService,
  ) {}

  private act(
    req: CcRequest,
    action: string,
    target?: { type: string; id: string },
    reason?: string,
  ) {
    const op = req.operator!;
    return this.audit.record(
      {
        operatorId: op.id,
        loginId: op.loginId,
        action,
        targetType: target?.type,
        targetId: target?.id,
        reason,
      },
      requestMeta(req),
    );
  }

  @CcPublic()
  @Post('auth/login')
  @HttpCode(200)
  async login(
    @Body() body: unknown,
    @Req() req: CcRequest,
    @Res({ passthrough: true }) res: HttpResponse,
  ) {
    const input = parseBody(loginBody, body);
    const result = await this.auth.login(input.loginId, input.password, requestMeta(req));
    res.setHeader('Set-Cookie', ccCookie(result.token, result.maxAgeSeconds));
    return { mustChangePassword: result.mustChangePassword };
  }

  @CcAllowPasswordChange()
  @Post('auth/change-password')
  @HttpCode(200)
  async changePassword(@Body() body: unknown, @Req() req: CcRequest) {
    const input = parseBody(passwordBody, body);
    await this.auth.changePassword(
      req.operator!,
      input.currentPassword,
      input.newPassword,
      requestMeta(req),
    );
    return { ok: true };
  }

  @CcAllowPasswordChange()
  @Post('auth/logout')
  @HttpCode(204)
  async logout(
    @Req() req: CcRequest,
    @Res({ passthrough: true }) res: HttpResponse,
  ): Promise<void> {
    await this.auth.logout(req.operator!, requestMeta(req));
    res.setHeader('Set-Cookie', ccCookie('', 0));
  }

  @CcAllowPasswordChange()
  @CcPassive()
  @Get('me')
  me(@Req() req: CcRequest) {
    const { id, loginId, name, role, region, stage } = req.operator!;
    return { id, loginId, name, role, region, mustChangePassword: stage === 'change_password' };
  }

  @CcPassive()
  @Get('queue')
  async queue(@Query() query: unknown, @Req() req: CcRequest) {
    const q = parseBody(queueQuery, query);
    if (!q.refresh) await this.act(req, `cc.queue_viewed`, undefined, q.view);
    return this.cases.queue(q.view);
  }

  @CcPassive()
  @Get('map')
  async map(@Query() query: unknown, @Req() req: CcRequest) {
    const q = parseBody(queueQuery, query);
    if (!q.refresh) await this.act(req, 'cc.map_viewed');
    return this.cases.map();
  }

  @CcPassive()
  @Get('cases/:id')
  async details(
    @Param('id', new ParseUUIDPipe()) id: string,
    @Query() query: unknown,
    @Req() req: CcRequest,
  ) {
    const q = parseBody(queueQuery, query);
    const details = await this.cases.details(id);
    if (!q.refresh) await this.act(req, 'cc.case_viewed', { type: 'sos', id });
    return details;
  }

  @CcRoles('operator', 'supervisor')
  @Post('cases/:id/claim')
  @HttpCode(204)
  async claim(@Param('id', new ParseUUIDPipe()) id: string, @Req() req: CcRequest): Promise<void> {
    await this.cases.claim(req.operator!, id);
    await this.act(req, 'cc.case_claimed', { type: 'sos', id });
  }

  @CcRoles('operator', 'supervisor')
  @Post('cases/:id/release')
  @HttpCode(204)
  async release(
    @Param('id', new ParseUUIDPipe()) id: string,
    @Req() req: CcRequest,
  ): Promise<void> {
    await this.cases.release(req.operator!, id);
    await this.act(req, 'cc.case_released', { type: 'sos', id });
  }

  @CcRoles('operator', 'supervisor')
  @Post('cases/:id/notes')
  @HttpCode(204)
  async note(
    @Param('id', new ParseUUIDPipe()) id: string,
    @Body() body: unknown,
    @Req() req: CcRequest,
  ): Promise<void> {
    await this.cases.addNote(req.operator!, id, parseBody(noteBody, body).body);
    await this.act(req, 'cc.case_note_added', { type: 'sos', id });
  }

  @CcRoles('operator', 'supervisor')
  @Post('cases/:id/close')
  @HttpCode(204)
  async close(
    @Param('id', new ParseUUIDPipe()) id: string,
    @Body() body: unknown,
    @Req() req: CcRequest,
  ): Promise<void> {
    const input = parseBody(closeBody, body);
    await this.cases.close(req.operator!, id, input.outcome, input.summary);
    await this.act(req, 'cc.case_closed', { type: 'sos', id }, input.outcome);
  }

  @CcRoles('operator', 'supervisor')
  @Post('cases/:id/reopen')
  @HttpCode(204)
  async reopen(
    @Param('id', new ParseUUIDPipe()) id: string,
    @Body() body: unknown,
    @Req() req: CcRequest,
  ): Promise<void> {
    const input = parseBody(reopenBody, body);
    await this.cases.reopen(req.operator!, id, input.reason);
    await this.act(req, 'cc.case_reopened', { type: 'sos', id }, input.reason);
  }

  @CcPassive()
  @Get('shifts')
  shifts(@Req() req: CcRequest) {
    return this.ops.shiftState(req.operator!);
  }

  @CcRoles('operator', 'supervisor')
  @Post('shifts/start')
  @HttpCode(204)
  async startShift(@Req() req: CcRequest): Promise<void> {
    await this.ops.startShift(req.operator!);
    await this.act(req, 'cc.shift_started');
  }

  @CcRoles('operator', 'supervisor')
  @Post('shifts/end')
  @HttpCode(204)
  async endShift(@Body() body: unknown, @Req() req: CcRequest): Promise<void> {
    await this.ops.endShift(req.operator!, parseBody(handoverBody, body).note);
    await this.act(req, 'cc.shift_ended');
  }

  @CcRoles('operator', 'supervisor')
  @Post('handovers/:id/acknowledge')
  @HttpCode(204)
  async acknowledge(
    @Param('id', new ParseUUIDPipe()) id: string,
    @Req() req: CcRequest,
  ): Promise<void> {
    await this.ops.acknowledge(req.operator!, id);
    await this.act(req, 'cc.handover_acknowledged', { type: 'shift', id });
  }

  @CcPassive()
  @CcRoles('supervisor', 'auditor')
  @Get('reports/summary')
  async summary(@Query() query: unknown, @Req() req: CcRequest) {
    if (!parseBody(queueQuery, query).refresh) await this.act(req, 'cc.report_viewed');
    return this.ops.summary();
  }

  @CcPassive()
  @CcRoles('supervisor', 'auditor')
  @Get('audit')
  async auditLog(
    @Query('before') before: string | undefined,
    @Query('refresh') refresh: string | undefined,
    @Req() req: CcRequest,
  ) {
    const cursor = before && /^\d{1,18}$/.test(before) ? before : undefined;
    if (!cursor && !refresh) await this.act(req, 'cc.audit_viewed');
    return this.ops.auditPage(50, cursor);
  }

  /** Is live data flowing? The website shows a "degraded" banner when this fails. */
  @CcPassive()
  @Get('health')
  async health() {
    await sql`SELECT 1`.execute(this.database.db);
    return { ok: true, at: new Date() };
  }
}
