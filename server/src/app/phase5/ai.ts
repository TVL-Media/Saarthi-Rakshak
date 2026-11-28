import { Body, Controller, Get, HttpCode, Injectable, Post, Req } from '@nestjs/common';
import { sql } from 'kysely';
import { z } from 'zod';
import { DatabaseService } from '../../database/database.module';
import { appError, parseAppBody, type AppRequest } from '../common/app-http';
import { AppSettings } from '../common/app-settings';
import { AppRateLimiter } from '../common/rate-limit';
import { OutgoingMessages } from '../messages/outgoing-messages';
import { Phase4Gate } from '../phase4/common';
import {
  analyse,
  extractUrls,
  MODEL_VERSION,
  normaliseDomain,
  registrableDomain,
  type Assessment,
  type Band,
  type Thresholds,
} from './risk-engine';

export const AI_NOTICE =
  'This check looks only at the text or link you paste in. It cannot see private chats, other apps, or anything you did not share. ' +
  'A result is a risk signal for a person to review. It is not proof, and it is never a finding that someone did something wrong. ' +
  'If a young person shares text under a family link and the result is High or Critical, their parent is told that a check needs attention, without the message itself.';

const analyzeBody = z.object({
  text: z.string().trim().min(3, { error: 'Paste some text or a link' }).max(5000),
  linkId: z.uuid().nullish(),
});
const feedbackBody = z.object({
  id: z.uuid(),
  alertId: z.uuid(),
  verdict: z.enum(['correct', 'false_positive', 'missed']),
});

@Injectable()
export class AiService {
  constructor(
    private readonly database: DatabaseService,
    private readonly settings: AppSettings,
    private readonly gate: Phase4Gate,
    private readonly messages: OutgoingMessages,
  ) {}

  private get db() {
    return this.database.db;
  }

  async thresholds(): Promise<Thresholds> {
    return {
      moderateAt: await this.settings.get('ai.moderate_at'),
      highAt: await this.settings.get('ai.high_at'),
      criticalAt: await this.settings.get('ai.critical_at'),
    };
  }

  /** Threat-list hits for the websites in the text (never calls anything outside). */
  private async feedHits(text: string) {
    const hits = new Map<string, { category: string; confidence: number }>();
    for (const url of extractUrls(text)) {
      const d = normaliseDomain(url);
      if (!d) continue;
      const reg = registrableDomain(d);
      const r = await sql<{ indicator: string; category: string; confidence: number }>`
        SELECT indicator, category, confidence FROM threat_indicators
         WHERE kind = 'domain' AND indicator IN (${d}, ${reg}) AND (expires_at IS NULL OR expires_at > now())
         ORDER BY confidence DESC LIMIT 1`.execute(this.db);
      if (r.rows[0])
        hits.set(r.rows[0].indicator, {
          category: r.rows[0].category,
          confidence: r.rows[0].confidence,
        });
    }
    return hits;
  }

  /** Runs the engine without saving anything (used by tests and the admin test set). */
  async assess(text: string): Promise<Assessment> {
    return analyse(text, await this.thresholds(), await this.feedHits(text));
  }

  private async linkFor(userId: string, linkId: string) {
    const r = await sql<{
      id: string;
      parent_user_id: string;
      child_user_id: string | null;
      status: string;
    }>`
      SELECT id, parent_user_id, child_user_id, status FROM child_links
       WHERE id = ${linkId} AND (parent_user_id = ${userId} OR child_user_id = ${userId})`.execute(
      this.db,
    );
    if (!r.rows[0]) throw appError.notFound('Link not found.');
    return r.rows[0];
  }

  async analyze(userId: string, input: z.infer<typeof analyzeBody>) {
    await this.gate.require('feature.ai_safety');
    const link = input.linkId ? await this.linkFor(userId, input.linkId) : null;
    const result = await this.assess(input.text);
    let alertId: string | null = null;
    if (result.band !== 'low') {
      const row = await sql<{ id: string }>`
        INSERT INTO ai_alerts (user_id, link_id, kind, band, risk_score, confidence, model_version, signals, excerpt)
        VALUES (${userId}, ${link?.id ?? null}, ${result.kinds[0]}, ${result.band}, ${result.riskScore}, ${result.confidence},
                ${result.modelVersion}, ${JSON.stringify(result.signals)}::jsonb, ${result.excerpt})
        RETURNING id`.execute(this.db);
      alertId = row.rows[0].id;
      const childShared = link && link.child_user_id === userId && link.status === 'active';
      if (childShared && (result.band === 'high' || result.band === 'critical')) {
        await this.messages.notifyUser(
          link.parent_user_id,
          'cyber_flag',
          'A safety check needs your attention',
          'A check your child ran came back High. Open the app to see what to do. The message itself is not shown here.',
          { alertId },
        );
      }
    }
    return {
      notice: AI_NOTICE,
      alertId,
      band: result.band,
      riskScore: result.riskScore,
      confidence: result.confidence,
      kinds: result.kinds,
      modelVersion: result.modelVersion,
      guidance: result.guidance,
      signals: result.signals.map((s) => ({ kind: s.kind, explanation: s.explanation })),
      // Always shown with a result, so nobody reads it as a verdict.
      disclaimer: 'This is a risk signal, not proof. A person should review it.',
    };
  }

  async feedback(userId: string, input: z.infer<typeof feedbackBody>) {
    await this.gate.require('feature.ai_safety');
    const a = await sql<{ id: string }>`
      SELECT a.id FROM ai_alerts a LEFT JOIN child_links l ON l.id = a.link_id
       WHERE a.id = ${input.alertId} AND (a.user_id = ${userId} OR l.parent_user_id = ${userId})`.execute(
      this.db,
    );
    if (!a.rows[0]) throw appError.notFound('Result not found.');
    await sql`
      INSERT INTO ai_feedback (id, alert_id, user_id, verdict) VALUES (${input.id}, ${input.alertId}, ${userId}, ${input.verdict})
      ON CONFLICT (id) DO NOTHING`.execute(this.db);
    if (input.verdict === 'false_positive') {
      await sql`UPDATE ai_alerts SET status = 'false_positive', reviewed_at = now() WHERE id = ${input.alertId} AND status = 'new'`.execute(
        this.db,
      );
    }
    return { ok: true };
  }

  async myAlerts(userId: string) {
    await this.gate.require('feature.ai_safety');
    const r = await sql<{
      id: string;
      kind: string;
      band: string;
      risk_score: number;
      confidence: string;
      status: string;
      created_at: Date;
      link_id: string | null;
    }>`
      SELECT a.id, a.kind, a.band, a.risk_score, a.confidence, a.status, a.created_at, a.link_id
        FROM ai_alerts a LEFT JOIN child_links l ON l.id = a.link_id
       WHERE a.user_id = ${userId} OR l.parent_user_id = ${userId}
       ORDER BY a.created_at DESC LIMIT 50`.execute(this.db);
    return {
      notice: AI_NOTICE,
      items: r.rows.map((a) => ({
        id: a.id,
        kind: a.kind,
        band: a.band,
        riskScore: a.risk_score,
        confidence: a.confidence,
        status: a.status,
        createdAt: a.created_at.toISOString(),
        linkId: a.link_id,
      })),
    };
  }

  // ---- Admin: metadata only, never the shared text ----

  async adminQueue() {
    const r = await sql<{
      id: string;
      kind: string;
      band: Band;
      risk_score: number;
      confidence: string;
      model_version: string;
      status: string;
      signals: { rule: string; explanation: string }[];
      created_at: Date;
    }>`
      SELECT id, kind, band, risk_score, confidence, model_version, status, signals, created_at FROM ai_alerts
       WHERE band IN ('high', 'critical') ORDER BY (status = 'new') DESC, created_at DESC LIMIT 200`.execute(
      this.db,
    );
    return {
      items: r.rows.map((a) => ({
        id: a.id,
        kind: a.kind,
        band: a.band,
        riskScore: a.risk_score,
        confidence: a.confidence,
        modelVersion: a.model_version,
        status: a.status,
        rules: a.signals.map((s) => s.rule),
        createdAt: a.created_at.toISOString(),
      })),
    };
  }

  async adminReview(
    adminId: string,
    id: string,
    status: 'reviewed' | 'false_positive' | 'confirmed_by_person',
  ) {
    const r =
      await sql`UPDATE ai_alerts SET status = ${status}, reviewed_by = ${adminId}, reviewed_at = now() WHERE id = ${id} RETURNING id`.execute(
        this.db,
      );
    if (r.rows.length === 0) throw appError.notFound('Result not found.');
    return { ok: true };
  }

  async adminStats() {
    const bands = await sql<{
      band: string;
      n: string;
    }>`SELECT band, count(*) AS n FROM ai_alerts GROUP BY band`.execute(this.db);
    const kinds = await sql<{
      kind: string;
      n: string;
    }>`SELECT kind, count(*) AS n FROM ai_alerts GROUP BY kind`.execute(this.db);
    const fb = await sql<{
      verdict: string;
      n: string;
    }>`SELECT verdict, count(*) AS n FROM ai_feedback GROUP BY verdict`.execute(this.db);
    const f = Object.fromEntries(fb.rows.map((x) => [x.verdict, Number(x.n)]));
    const totalFb = (f.correct ?? 0) + (f.false_positive ?? 0);
    const active = await sql<{
      version: string;
    }>`SELECT version FROM ai_rule_sets WHERE active`.execute(this.db);
    return {
      modelVersion: active.rows[0]?.version ?? MODEL_VERSION,
      thresholds: await this.thresholds(),
      byBand: Object.fromEntries(bands.rows.map((x) => [x.band, Number(x.n)])),
      byKind: Object.fromEntries(kinds.rows.map((x) => [x.kind, Number(x.n)])),
      feedback: {
        correct: f.correct ?? 0,
        falsePositive: f.false_positive ?? 0,
        missed: f.missed ?? 0,
      },
      falsePositiveRate: totalFb > 0 ? Math.round(((f.false_positive ?? 0) / totalFb) * 100) : null,
    };
  }

  async testCases() {
    const r = await sql<{
      id: string;
      text: string;
      expected_kind: string | null;
      expected_band: string;
      note: string | null;
    }>`
      SELECT id, text, expected_kind, expected_band, note FROM ai_test_cases ORDER BY created_at DESC`.execute(
      this.db,
    );
    return {
      items: r.rows.map((c) => ({
        id: c.id,
        text: c.text,
        expectedKind: c.expected_kind,
        expectedBand: c.expected_band,
        note: c.note,
      })),
    };
  }

  async addTestCase(
    adminId: string,
    input: { text: string; expectedKind?: string | null; expectedBand: Band; note?: string | null },
  ) {
    await sql`
      INSERT INTO ai_test_cases (text, expected_kind, expected_band, note, created_by)
      VALUES (${input.text}, ${input.expectedKind ?? null}, ${input.expectedBand}, ${input.note ?? null}, ${adminId})`.execute(
      this.db,
    );
    return this.testCases();
  }

  async deleteTestCase(id: string) {
    await sql`DELETE FROM ai_test_cases WHERE id = ${id}`.execute(this.db);
    return this.testCases();
  }

  /** Runs every saved case through the engine: false positives and false negatives show up here. */
  async runTests() {
    const cases = await this.testCases();
    const results = [];
    for (const c of cases.items) {
      const a = await this.assess(c.text);
      const bandOk = a.band === c.expectedBand;
      const kindOk = !c.expectedKind || a.kinds.includes(c.expectedKind as never);
      results.push({
        id: c.id,
        expectedBand: c.expectedBand,
        gotBand: a.band,
        expectedKind: c.expectedKind,
        gotKinds: a.kinds,
        passed: bandOk && kindOk,
        problem:
          bandOk && kindOk
            ? null
            : rank(a.band) > rank(c.expectedBand as Band)
              ? 'false_positive'
              : 'false_negative',
      });
    }
    const passed = results.filter((r) => r.passed).length;
    return { total: results.length, passed, failed: results.length - passed, results };
  }
}

const rank = (b: Band) => ['low', 'moderate', 'high', 'critical'].indexOf(b);

@Controller('v1')
export class AiController {
  constructor(
    private readonly service: AiService,
    private readonly limiter: AppRateLimiter,
  ) {}

  @Post('ai/analyze')
  @HttpCode(200)
  async analyze(@Req() req: AppRequest, @Body() body: unknown) {
    await this.limiter.check(`ai:${req.user!.id}`, 60, 3600);
    return this.service.analyze(req.user!.id, parseAppBody(analyzeBody, body));
  }

  @Post('ai/feedback')
  @HttpCode(200)
  feedback(@Req() req: AppRequest, @Body() body: unknown) {
    return this.service.feedback(req.user!.id, parseAppBody(feedbackBody, body));
  }

  @Get('ai/alerts')
  alerts(@Req() req: AppRequest) {
    return this.service.myAlerts(req.user!.id);
  }
}
