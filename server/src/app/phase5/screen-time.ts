import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  Injectable,
  Param,
  ParseUUIDPipe,
  Post,
  Put,
  Req,
} from '@nestjs/common';
import { sql } from 'kysely';
import { z } from 'zod';
import { DatabaseService } from '../../database/database.module';
import { appError, parseAppBody, type AppRequest } from '../common/app-http';
import { AppRateLimiter } from '../common/rate-limit';
import { Phase4Gate } from '../phase4/common';

const uuid = new ParseUUIDPipe({ exceptionFactory: () => appError.notFound('Not found.') });

export const CATEGORIES = [
  'game',
  'social',
  'video',
  'education',
  'communication',
  'productivity',
  'other',
] as const;

export const SCREEN_TIME_NOTICE =
  'Screen time shows how long each app was open on a paired Android phone. It does not show what was done inside an app, ' +
  'messages, or browsing. The phone must have Usage access allowed. Spending inside games is not visible to any app.';

const day = z.string().regex(/^\d{4}-\d{2}-\d{2}$/, { error: 'Use the date as YYYY-MM-DD' });
const time = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, { error: 'Use the time as HH:MM' });

const usageBody = z.object({
  deviceId: z.uuid(),
  day,
  items: z
    .array(
      z.object({
        app: z.string().trim().min(1).max(200),
        label: z.string().trim().max(100).nullish(),
        category: z.enum(CATEGORIES).default('other'),
        seconds: z.number().int().min(0).max(86400),
      }),
    )
    .max(300),
});

const ruleBody = z
  .object({
    id: z.uuid(),
    ruleType: z.enum(['daily_limit', 'category_limit', 'app_limit', 'bedtime']),
    category: z.enum(CATEGORIES).nullish(),
    app: z.string().trim().max(200).nullish(),
    limitMinutes: z.number().int().min(1).max(1440).nullish(),
    startTime: time.nullish(),
    endTime: time.nullish(),
  })
  .superRefine((r, ctx) => {
    const need = (ok: boolean, message: string) => !ok && ctx.addIssue({ code: 'custom', message });
    if (r.ruleType === 'bedtime')
      need(Boolean(r.startTime && r.endTime), 'Bedtime needs a start and an end time');
    else need(Boolean(r.limitMinutes), 'Set the limit in minutes');
    if (r.ruleType === 'category_limit') need(Boolean(r.category), 'Choose a category');
    if (r.ruleType === 'app_limit') need(Boolean(r.app), 'Choose an app');
  });

const toggleBody = z.object({ enabled: z.boolean() });

interface RuleRow {
  id: string;
  rule_type: string;
  category: string | null;
  app_identifier: string | null;
  limit_minutes: number | null;
  start_time: string | null;
  end_time: string | null;
  enabled: boolean;
}
const ruleOut = (r: RuleRow) => ({
  id: r.id,
  ruleType: r.rule_type,
  category: r.category,
  app: r.app_identifier,
  limitMinutes: r.limit_minutes,
  startTime: r.start_time ? r.start_time.slice(0, 5) : null,
  endTime: r.end_time ? r.end_time.slice(0, 5) : null,
  enabled: r.enabled,
});

@Injectable()
export class ScreenTimeService {
  constructor(
    private readonly database: DatabaseService,
    private readonly gate: Phase4Gate,
  ) {}

  private get db() {
    return this.database.db;
  }

  private async parentLink(parentId: string, linkId: string) {
    const r = await sql<{
      id: string;
    }>`SELECT id FROM child_links WHERE id = ${linkId} AND parent_user_id = ${parentId}`.execute(
      this.db,
    );
    if (!r.rows[0]) throw appError.notFound('Link not found.');
  }

  /** Usage is added up, never lowered: a phone resending an earlier total changes nothing. */
  async ingest(childId: string, input: z.infer<typeof usageBody>) {
    await this.gate.require('feature.screen_time');
    const dev = await sql<{ platform: string }>`
      SELECT d.platform FROM child_devices d JOIN child_links l ON l.id = d.link_id
       WHERE d.id = ${input.deviceId} AND d.status = 'active' AND l.child_user_id = ${childId} AND l.status = 'active'`.execute(
      this.db,
    );
    if (!dev.rows[0]) throw appError.notFound('Device not found.');
    if (dev.rows[0].platform !== 'android')
      throw appError.conflict('Screen time is only available on Android.');
    const today = new Date();
    const d = new Date(`${input.day}T00:00:00Z`);
    if (
      Number.isNaN(d.getTime()) ||
      d.getTime() > today.getTime() + 86_400_000 ||
      d.getTime() < today.getTime() - 8 * 86_400_000
    ) {
      throw appError.invalidInput('That day is outside the last 7 days.');
    }
    for (const it of input.items) {
      await sql`
        INSERT INTO usage_daily (device_id, day, app_identifier, app_label, category, seconds)
        VALUES (${input.deviceId}, ${input.day}::date, ${it.app}, ${it.label ?? null}, ${it.category}, ${it.seconds})
        ON CONFLICT (device_id, day, app_identifier) DO UPDATE
          SET seconds = GREATEST(usage_daily.seconds, EXCLUDED.seconds), category = EXCLUDED.category,
              app_label = coalesce(EXCLUDED.app_label, usage_daily.app_label), updated_at = now()`.execute(
        this.db,
      );
    }
    await sql`UPDATE child_devices SET last_seen_at = now() WHERE id = ${input.deviceId}`.execute(
      this.db,
    );
    return { ok: true, saved: input.items.length };
  }

  /** What the child's phone must enforce. Rules are the parent's; the child can read them. */
  async restrictionsForChild(childId: string) {
    await this.gate.require('feature.screen_time');
    const r = await sql<RuleRow>`
      SELECT r.* FROM screen_time_rules r JOIN child_links l ON l.id = r.link_id
       WHERE l.child_user_id = ${childId} AND l.status = 'active' AND r.enabled ORDER BY r.created_at`.execute(
      this.db,
    );
    return { rules: r.rows.map(ruleOut) };
  }

  async overview(parentId: string, linkId: string) {
    await this.gate.require('feature.screen_time');
    await this.parentLink(parentId, linkId);
    const perDay = await sql<{ day: string; seconds: string; gaming: string }>`
      SELECT u.day::text AS day, sum(u.seconds) AS seconds,
             coalesce(sum(u.seconds) FILTER (WHERE u.category = 'game'), 0) AS gaming
        FROM usage_daily u JOIN child_devices d ON d.id = u.device_id
       WHERE d.link_id = ${linkId} AND u.day >= current_date - 6
       GROUP BY u.day ORDER BY u.day`.execute(this.db);
    const top = await sql<{
      app_identifier: string;
      app_label: string | null;
      category: string;
      seconds: string;
    }>`
      SELECT u.app_identifier, max(u.app_label) AS app_label, max(u.category) AS category, sum(u.seconds) AS seconds
        FROM usage_daily u JOIN child_devices d ON d.id = u.device_id
       WHERE d.link_id = ${linkId} AND u.day = current_date
       GROUP BY u.app_identifier ORDER BY sum(u.seconds) DESC LIMIT 10`.execute(this.db);
    const rules =
      await sql<RuleRow>`SELECT * FROM screen_time_rules WHERE link_id = ${linkId} ORDER BY created_at`.execute(
        this.db,
      );
    const devices = await sql<{ n: string; reporting: string }>`
      SELECT count(*) AS n,
             count(*) FILTER (WHERE EXISTS (SELECT 1 FROM device_permissions p WHERE p.device_id = d.id
                                               AND p.permission = 'usage_access' AND p.status = 'granted')) AS reporting
        FROM child_devices d WHERE d.link_id = ${linkId} AND d.status = 'active' AND d.platform = 'android'`.execute(
      this.db,
    );
    const days = perDay.rows.map((x) => ({
      day: x.day,
      minutes: Math.round(Number(x.seconds) / 60),
      gamingMinutes: Math.round(Number(x.gaming) / 60),
    }));
    const todayKey = new Date().toISOString().slice(0, 10);
    return {
      notice: SCREEN_TIME_NOTICE,
      androidDevices: Number(devices.rows[0].n),
      devicesReporting: Number(devices.rows[0].reporting),
      todayMinutes: days.find((x) => x.day === todayKey)?.minutes ?? 0,
      days,
      topApps: top.rows.map((t) => ({
        app: t.app_identifier,
        label: t.app_label ?? t.app_identifier,
        category: t.category,
        minutes: Math.round(Number(t.seconds) / 60),
      })),
      rules: rules.rows.map(ruleOut),
    };
  }

  async addRule(parentId: string, linkId: string, input: z.infer<typeof ruleBody>) {
    await this.gate.require('feature.screen_time');
    await this.parentLink(parentId, linkId);
    const n = await sql<{
      n: string;
    }>`SELECT count(*) AS n FROM screen_time_rules WHERE link_id = ${linkId}`.execute(this.db);
    if (Number(n.rows[0].n) >= 20) throw appError.limitReached('You can set up to 20 rules.');
    const r = await sql<RuleRow>`
      INSERT INTO screen_time_rules (id, link_id, rule_type, category, app_identifier, limit_minutes, start_time, end_time)
      VALUES (${input.id}, ${linkId}, ${input.ruleType}, ${input.category ?? null}, ${input.app ?? null},
              ${input.limitMinutes ?? null}, ${input.startTime ?? null}, ${input.endTime ?? null})
      ON CONFLICT (id) DO UPDATE SET id = screen_time_rules.id
      RETURNING *`.execute(this.db);
    return ruleOut(r.rows[0]);
  }

  async setRuleEnabled(parentId: string, linkId: string, ruleId: string, enabled: boolean) {
    await this.gate.require('feature.screen_time');
    await this.parentLink(parentId, linkId);
    const r =
      await sql<RuleRow>`UPDATE screen_time_rules SET enabled = ${enabled} WHERE id = ${ruleId} AND link_id = ${linkId} RETURNING *`.execute(
        this.db,
      );
    if (!r.rows[0]) throw appError.notFound('Rule not found.');
    return ruleOut(r.rows[0]);
  }

  async deleteRule(parentId: string, linkId: string, ruleId: string) {
    await this.gate.require('feature.screen_time');
    await this.parentLink(parentId, linkId);
    await sql`DELETE FROM screen_time_rules WHERE id = ${ruleId} AND link_id = ${linkId}`.execute(
      this.db,
    );
    return { ok: true };
  }

  /** Old usage rows are removed after 90 days. */
  async purgeOld(): Promise<void> {
    await sql`DELETE FROM usage_daily WHERE day < current_date - 90`.execute(this.db);
    await sql`DELETE FROM web_events WHERE occurred_at < now() - interval '90 days'`.execute(
      this.db,
    );
  }
}

@Controller('v1')
export class ScreenTimeController {
  constructor(
    private readonly service: ScreenTimeService,
    private readonly limiter: AppRateLimiter,
  ) {}

  @Post('child/screen-time')
  @HttpCode(200)
  async ingest(@Req() req: AppRequest, @Body() body: unknown) {
    await this.limiter.check(`usage:${req.user!.id}`, 240, 3600);
    return this.service.ingest(req.user!.id, parseAppBody(usageBody, body));
  }

  @Get('child/restrictions')
  restrictions(@Req() req: AppRequest) {
    return this.service.restrictionsForChild(req.user!.id);
  }

  @Get('screen-time/:linkId')
  overview(@Req() req: AppRequest, @Param('linkId', uuid) linkId: string) {
    return this.service.overview(req.user!.id, linkId);
  }

  @Post('screen-time/:linkId/rules')
  @HttpCode(200)
  add(@Req() req: AppRequest, @Param('linkId', uuid) linkId: string, @Body() body: unknown) {
    return this.service.addRule(req.user!.id, linkId, parseAppBody(ruleBody, body));
  }

  @Put('screen-time/:linkId/rules/:ruleId')
  toggle(
    @Req() req: AppRequest,
    @Param('linkId', uuid) linkId: string,
    @Param('ruleId', uuid) ruleId: string,
    @Body() body: unknown,
  ) {
    return this.service.setRuleEnabled(
      req.user!.id,
      linkId,
      ruleId,
      parseAppBody(toggleBody, body).enabled,
    );
  }

  @Delete('screen-time/:linkId/rules/:ruleId')
  remove(
    @Req() req: AppRequest,
    @Param('linkId', uuid) linkId: string,
    @Param('ruleId', uuid) ruleId: string,
  ) {
    return this.service.deleteRule(req.user!.id, linkId, ruleId);
  }
}
