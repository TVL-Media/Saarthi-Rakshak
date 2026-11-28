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
  Req,
} from '@nestjs/common';
import { createHash } from 'node:crypto';
import { sql } from 'kysely';
import { z } from 'zod';
import { DatabaseService } from '../../database/database.module';
import { appError, parseAppBody, type AppRequest } from '../common/app-http';
import { AppRateLimiter } from '../common/rate-limit';
import { Phase4Gate } from '../phase4/common';
import { assessUrl, normaliseDomain, registrableDomain } from './risk-engine';

const uuid = new ParseUUIDPipe({ exceptionFactory: () => appError.notFound('Not found.') });

export const WEB_NOTICE =
  'Website protection blocks websites on the list you set and sites known to be harmful. It only records the websites it blocked, never the sites that were allowed or the pages opened. ' +
  'It works on Android through a local VPN on the phone: your child’s traffic is not sent to us.';

const checkBody = z.object({ domain: z.string().trim().min(3).max(300) });
const ruleBody = z.object({
  domain: z.string().trim().min(3).max(300),
  action: z.enum(['block', 'allow']),
});
const eventsBody = z.object({
  deviceId: z.uuid(),
  items: z
    .array(
      z.object({
        domain: z.string().trim().min(3).max(300),
        reason: z.string().trim().max(60).default('blocked'),
      }),
    )
    .min(1)
    .max(100),
});

export type WebDecision = {
  action: 'block' | 'warn' | 'allow';
  reason: string;
  source: 'parent' | 'admin' | 'threat_feed' | 'heuristic' | 'none';
};

@Injectable()
export class WebProtectionService {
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

  /** Looks up a domain in the threat list (the domain itself or the site it belongs to). */
  async indicatorFor(domain: string) {
    const reg = registrableDomain(domain);
    const r = await sql<{ category: string; confidence: number }>`
      SELECT category, confidence FROM threat_indicators
       WHERE kind = 'domain' AND indicator IN (${domain}, ${reg}) AND (expires_at IS NULL OR expires_at > now())
       ORDER BY confidence DESC LIMIT 1`.execute(this.db);
    return r.rows[0] ?? null;
  }

  async decide(domain: string, linkId: string | null): Promise<WebDecision> {
    const reg = registrableDomain(domain);
    const rules = await sql<{ link_id: string | null; action: string }>`
      SELECT link_id, action FROM web_rules
       WHERE domain IN (${domain}, ${reg}) AND (link_id IS NULL OR link_id = ${linkId})`.execute(
      this.db,
    );
    const own = rules.rows.find((r) => r.link_id !== null);
    const global = rules.rows.find((r) => r.link_id === null && r.action === 'block');
    if (global)
      return {
        action: 'block',
        reason: 'Blocked for everyone by Sarthi Rakshak.',
        source: 'admin',
      };
    const hit = await this.indicatorFor(domain);
    if (hit && hit.confidence >= 70)
      return {
        action: 'block',
        reason: `Known harmful website (${hit.category}).`,
        source: 'threat_feed',
      };
    if (own) {
      return own.action === 'block'
        ? { action: 'block', reason: 'Blocked by a parent.', source: 'parent' }
        : { action: 'allow', reason: 'Allowed by a parent.', source: 'parent' };
    }
    const signals = assessUrl(domain);
    const score = signals.reduce((a, s) => a + s.weight, 0);
    if (score >= 40)
      return {
        action: 'warn',
        reason: signals.map((s) => s.explanation).join(' '),
        source: 'heuristic',
      };
    return {
      action: 'allow',
      reason: 'No problem found. This check cannot see everything.',
      source: 'none',
    };
  }

  async check(input: z.infer<typeof checkBody>, linkId: string | null) {
    await this.gate.require('feature.web_protection');
    const domain = normaliseDomain(input.domain);
    if (!domain) throw appError.invalidInput('Enter a website address like example.com');
    return { domain, ...(await this.decide(domain, linkId)) };
  }

  /** The list the phone filters with. Compact, versioned, and capped. */
  async filterForChild(childId: string) {
    await this.gate.require('feature.web_protection');
    const link = await sql<{ id: string }>`
      SELECT id FROM child_links WHERE child_user_id = ${childId} AND status = 'active' ORDER BY created_at DESC LIMIT 1`.execute(
      this.db,
    );
    const linkId = link.rows[0]?.id ?? null;
    const rules = await sql<{ domain: string; action: string; own: boolean }>`
      SELECT domain, action, link_id IS NOT NULL AS own FROM web_rules
       WHERE link_id IS NULL OR link_id = ${linkId}`.execute(this.db);
    const feed = await sql<{ indicator: string }>`
      SELECT indicator FROM threat_indicators
       WHERE kind = 'domain' AND confidence >= 70 AND (expires_at IS NULL OR expires_at > now())
       ORDER BY confidence DESC, id DESC LIMIT 4000`.execute(this.db);
    const allow = rules.rows
      .filter((r) => r.own && r.action === 'allow')
      .map((r) => r.domain)
      .sort();
    const block = [
      ...new Set([
        ...rules.rows.filter((r) => r.action === 'block').map((r) => r.domain),
        ...feed.rows.map((f) => f.indicator),
      ]),
    ]
      .sort()
      .slice(0, 5000);
    const version = createHash('sha1')
      .update(JSON.stringify([block, allow]))
      .digest('hex')
      .slice(0, 12);
    return { version, block, allow };
  }

  async recordEvents(childId: string, input: z.infer<typeof eventsBody>) {
    await this.gate.require('feature.web_protection');
    const dev = await sql<{ link_id: string }>`
      SELECT d.link_id FROM child_devices d JOIN child_links l ON l.id = d.link_id
       WHERE d.id = ${input.deviceId} AND d.status = 'active' AND l.child_user_id = ${childId} AND l.status = 'active'`.execute(
      this.db,
    );
    if (!dev.rows[0]) throw appError.notFound('Device not found.');
    let saved = 0;
    for (const it of input.items) {
      const domain = normaliseDomain(it.domain);
      if (!domain) continue;
      // The same site blocked again within 10 minutes is one alert, not a flood.
      const r = await sql`
        INSERT INTO web_events (device_id, link_id, domain, reason)
        SELECT ${input.deviceId}, ${dev.rows[0].link_id}, ${domain}, ${it.reason}
         WHERE NOT EXISTS (SELECT 1 FROM web_events WHERE device_id = ${input.deviceId} AND domain = ${domain}
                             AND occurred_at > now() - interval '10 minutes')
        RETURNING id`.execute(this.db);
      saved += r.rows.length;
    }
    await sql`UPDATE child_devices SET last_seen_at = now() WHERE id = ${input.deviceId}`.execute(
      this.db,
    );
    return { ok: true, saved };
  }

  async overview(parentId: string, linkId: string) {
    await this.gate.require('feature.web_protection');
    await this.parentLink(parentId, linkId);
    const rules = await sql<{ id: string; domain: string; action: string; created_at: Date }>`
      SELECT id, domain, action, created_at FROM web_rules WHERE link_id = ${linkId} ORDER BY created_at DESC`.execute(
      this.db,
    );
    const events = await sql<{ id: string; domain: string; reason: string; occurred_at: Date }>`
      SELECT id, domain, reason, occurred_at FROM web_events WHERE link_id = ${linkId} ORDER BY occurred_at DESC LIMIT 50`.execute(
      this.db,
    );
    return {
      notice: WEB_NOTICE,
      rules: rules.rows.map((r) => ({
        id: r.id,
        domain: r.domain,
        action: r.action,
        createdAt: r.created_at.toISOString(),
      })),
      alerts: events.rows.map((e) => ({
        id: e.id,
        domain: e.domain,
        reason: e.reason,
        at: e.occurred_at.toISOString(),
      })),
    };
  }

  async addRule(parentId: string, linkId: string, input: z.infer<typeof ruleBody>) {
    await this.gate.require('feature.web_protection');
    await this.parentLink(parentId, linkId);
    const domain = normaliseDomain(input.domain);
    if (!domain) throw appError.invalidInput('Enter a website address like example.com');
    const n = await sql<{
      n: string;
    }>`SELECT count(*) AS n FROM web_rules WHERE link_id = ${linkId}`.execute(this.db);
    if (Number(n.rows[0].n) >= 200)
      throw appError.limitReached('You can keep up to 200 websites in your list.');
    await sql`
      INSERT INTO web_rules (link_id, domain, action, source, created_by)
      VALUES (${linkId}, ${domain}, ${input.action}, 'parent', ${parentId})
      ON CONFLICT (coalesce(link_id, '00000000-0000-0000-0000-000000000000'::uuid), domain)
      DO UPDATE SET action = EXCLUDED.action`.execute(this.db);
    return this.overview(parentId, linkId);
  }

  async deleteRule(parentId: string, linkId: string, id: string) {
    await this.gate.require('feature.web_protection');
    await this.parentLink(parentId, linkId);
    await sql`DELETE FROM web_rules WHERE id = ${id} AND link_id = ${linkId}`.execute(this.db);
    return this.overview(parentId, linkId);
  }
}

@Controller('v1')
export class WebProtectionController {
  constructor(
    private readonly service: WebProtectionService,
    private readonly limiter: AppRateLimiter,
  ) {}

  @Post('web-protection/check')
  @HttpCode(200)
  async check(@Req() req: AppRequest, @Body() body: unknown) {
    await this.limiter.check(`web-check:${req.user!.id}`, 120, 3600);
    return this.service.check(parseAppBody(checkBody, body), null);
  }

  @Get('web-protection/:linkId')
  overview(@Req() req: AppRequest, @Param('linkId', uuid) linkId: string) {
    return this.service.overview(req.user!.id, linkId);
  }

  @Post('web-protection/:linkId/rules')
  @HttpCode(200)
  add(@Req() req: AppRequest, @Param('linkId', uuid) linkId: string, @Body() body: unknown) {
    return this.service.addRule(req.user!.id, linkId, parseAppBody(ruleBody, body));
  }

  @Delete('web-protection/:linkId/rules/:id')
  remove(
    @Req() req: AppRequest,
    @Param('linkId', uuid) linkId: string,
    @Param('id', uuid) id: string,
  ) {
    return this.service.deleteRule(req.user!.id, linkId, id);
  }

  @Get('child/web-filter')
  filter(@Req() req: AppRequest) {
    return this.service.filterForChild(req.user!.id);
  }

  @Post('child/web-events')
  @HttpCode(200)
  async events(@Req() req: AppRequest, @Body() body: unknown) {
    await this.limiter.check(`web-events:${req.user!.id}`, 120, 3600);
    return this.service.recordEvents(req.user!.id, parseAppBody(eventsBody, body));
  }
}
