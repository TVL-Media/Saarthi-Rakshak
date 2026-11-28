import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  NotFoundException,
  Param,
  ParseUUIDPipe,
  Post,
  Req,
} from '@nestjs/common';
import { sql } from 'kysely';
import { z } from 'zod';
import { Roles } from '../../auth/auth.decorators';
import { parseBody, type HttpRequest } from '../../common/http';
import { DatabaseService } from '../../database/database.module';
import { AiService } from './ai';
import { IntegrationStatus, ThreatFeedService } from './adapters';
import { DevicesService } from './devices';
import { MeetingsService } from './meetings';
import { normaliseDomain } from './risk-engine';

const uuid = new ParseUUIDPipe({ exceptionFactory: () => new NotFoundException('Not found') });

const review = z.object({ status: z.enum(['reviewed', 'false_positive', 'confirmed_by_person']) });
const testCase = z.object({
  text: z.string().trim().min(3).max(2000),
  expectedKind: z
    .enum(['grooming', 'blackmail', 'romance_scam', 'self_harm', 'suspicious_url', 'bullying'])
    .nullish(),
  expectedBand: z.enum(['low', 'moderate', 'high', 'critical']),
  note: z.string().trim().max(200).nullish(),
});
const webRule = z.object({ domain: z.string().trim().min(3).max(300) });
const indicator = z.object({
  indicator: z.string().trim().min(3).max(300),
  category: z.string().trim().min(2).max(40),
  confidence: z.number().int().min(1).max(100),
  expiresInDays: z.number().int().min(1).max(365).default(30),
});

/** Admin side of the family-safety platform. Counts and rule quality only: never names, places, messages or browsing. */
@Controller('admin/phase5')
export class AdminPlatformController {
  constructor(
    private readonly database: DatabaseService,
    private readonly meetings: MeetingsService,
    private readonly devices: DevicesService,
    private readonly ai: AiService,
    private readonly integrations: IntegrationStatus,
    private readonly feed: ThreatFeedService,
  ) {}

  @Get('summary')
  async summary() {
    return {
      meetings: await this.meetings.adminSummary(),
      devices: await this.devices.adminSummary(),
      integrations: this.integrations.get(),
    };
  }

  @Get('ai/stats')
  aiStats() {
    return this.ai.adminStats();
  }

  @Get('ai/queue')
  aiQueue() {
    return this.ai.adminQueue();
  }

  @Post('ai/queue/:id/review')
  @HttpCode(200)
  aiReview(@Req() req: HttpRequest, @Param('id', uuid) id: string, @Body() body: unknown) {
    return this.ai.adminReview(req.admin!.id, id, parseBody(review, body).status);
  }

  @Get('ai/tests')
  tests() {
    return this.ai.testCases();
  }

  @Roles('super_admin')
  @Post('ai/tests')
  @HttpCode(200)
  addTest(@Req() req: HttpRequest, @Body() body: unknown) {
    return this.ai.addTestCase(req.admin!.id, parseBody(testCase, body));
  }

  @Roles('super_admin')
  @Delete('ai/tests/:id')
  deleteTest(@Param('id', uuid) id: string) {
    return this.ai.deleteTestCase(id);
  }

  @Post('ai/tests/run')
  @HttpCode(200)
  runTests() {
    return this.ai.runTests();
  }

  // ---- Website protection: the list for everyone ----

  @Get('web/rules')
  async webRules() {
    const r = await sql<{ id: string; domain: string; created_at: Date }>`
      SELECT id, domain, created_at FROM web_rules WHERE link_id IS NULL AND action = 'block' ORDER BY created_at DESC LIMIT 500`.execute(
      this.database.db,
    );
    return {
      items: r.rows.map((x) => ({
        id: x.id,
        domain: x.domain,
        createdAt: x.created_at.toISOString(),
      })),
    };
  }

  @Roles('super_admin')
  @Post('web/rules')
  @HttpCode(200)
  async addWebRule(@Req() req: HttpRequest, @Body() body: unknown) {
    const domain = normaliseDomain(parseBody(webRule, body).domain);
    if (!domain) throw new NotFoundException('Enter a website address like example.com');
    await sql`
      INSERT INTO web_rules (link_id, domain, action, source, created_by) VALUES (NULL, ${domain}, 'block', 'admin', ${req.admin!.id})
      ON CONFLICT (coalesce(link_id, '00000000-0000-0000-0000-000000000000'::uuid), domain) DO NOTHING`.execute(
      this.database.db,
    );
    return this.webRules();
  }

  @Roles('super_admin')
  @Delete('web/rules/:id')
  async deleteWebRule(@Param('id', uuid) id: string) {
    await sql`DELETE FROM web_rules WHERE id = ${id} AND link_id IS NULL`.execute(this.database.db);
    return this.webRules();
  }

  @Get('web/indicators')
  async indicators() {
    const r = await sql<{
      id: string;
      indicator: string;
      category: string;
      confidence: number;
      source: string;
      expires_at: Date | null;
    }>`
      SELECT id, indicator, category, confidence, source, expires_at FROM threat_indicators ORDER BY id DESC LIMIT 200`.execute(
      this.database.db,
    );
    const n = await sql<{ n: string }>`SELECT count(*) AS n FROM threat_indicators`.execute(
      this.database.db,
    );
    return {
      total: Number(n.rows[0].n),
      feed: { configured: this.feed.configured, name: this.feed.name },
      items: r.rows.map((x) => ({
        id: x.id,
        indicator: x.indicator,
        category: x.category,
        confidence: x.confidence,
        source: x.source,
        expiresAt: x.expires_at ? x.expires_at.toISOString() : null,
      })),
    };
  }

  @Roles('super_admin')
  @Post('web/indicators')
  @HttpCode(200)
  async addIndicator(@Body() body: unknown) {
    const b = parseBody(indicator, body);
    const domain = normaliseDomain(b.indicator);
    if (!domain) throw new NotFoundException('Enter a website address like example.com');
    await sql`
      INSERT INTO threat_indicators (indicator, kind, category, confidence, source, expires_at)
      VALUES (${domain}, 'domain', ${b.category}, ${b.confidence}, 'admin', now() + make_interval(days => ${b.expiresInDays}))
      ON CONFLICT (indicator, source) DO UPDATE SET category = EXCLUDED.category, confidence = EXCLUDED.confidence, expires_at = EXCLUDED.expires_at`.execute(
      this.database.db,
    );
    return this.indicators();
  }

  @Roles('super_admin')
  @Post('web/feed/sync')
  @HttpCode(200)
  syncFeed() {
    return this.feed.sync();
  }
}
