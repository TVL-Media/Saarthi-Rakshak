/* eslint-disable @typescript-eslint/no-explicit-any, @typescript-eslint/no-unsafe-member-access, @typescript-eslint/no-unsafe-call, @typescript-eslint/no-unsafe-return, @typescript-eslint/no-unsafe-assignment */
import { randomUUID } from 'node:crypto';
import type { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import Redis from 'ioredis';
import { type Kysely } from 'kysely';
import request, { type Response } from 'supertest';
import type { App } from 'supertest/types';
import { configureApp } from '../src/app-setup';
import { AppModule } from '../src/app.module';
import { FakePhoneTokenVerifier } from '../src/app/auth/phone-token-verifier';
import { hashPassword } from '../src/auth/password';
import { ENV } from '../src/config/env.module';
import { activeConnections, validateEnv, type Env } from '../src/config/env.schema';
import type { Database } from '../src/database/types';
import { openTestDatabase, resetTestDatabase } from './test-database';

let app: INestApplication;
let db: Kysely<Database>;
let redis: Redis;
let env: Env;
const PASSWORD = 'river-mango-lantern-42';

beforeAll(async () => {
  db = await openTestDatabase();
  env = { ...validateEnv(process.env), ADMIN_TWO_STEP: 'off' };
  redis = new Redis(activeConnections(env).redisUrl);
  const moduleRef = await Test.createTestingModule({ imports: [AppModule] })
    .overrideProvider(ENV)
    .useValue(env)
    .compile();
  app = moduleRef.createNestApplication();
  configureApp(app, env);
  await app.init();
});

beforeEach(async () => {
  await resetTestDatabase(db);
  await redis.flushdb();
});

afterAll(async () => {
  await app?.close();
  redis?.disconnect();
  await db?.destroy();
});

type Res = Omit<Response, 'body'> & { body: Record<string, any> };
const server = () => request(app.getHttpServer() as App);

async function admin(role: 'super_admin' | 'support_admin') {
  const email = `${role}@example.test`;
  await db
    .insertInto('admins')
    .values({ name: role, email, role, password_hash: await hashPassword(PASSWORD) })
    .execute();
  const login = await server()
    .post('/admin/auth/login')
    .set('Origin', env.ADMIN_PANEL_ORIGIN)
    .send({ email, password: PASSWORD });
  const cookie = (login.headers['set-cookie'] as unknown as string[])[0].split(';')[0];
  return {
    get: (path: string): Promise<Res> =>
      server()
        .get(path)
        .set('Cookie', cookie)
        .then((r) => r as Res),
    post: (path: string, body: object = {}): Promise<Res> =>
      server()
        .post(path)
        .set('Origin', env.ADMIN_PANEL_ORIGIN)
        .set('Cookie', cookie)
        .send(body)
        .then((r) => r as Res),
  };
}

/** A signed-in app user (the test phone-token verifier accepts a made-up token). */
async function appUser(phone = '+919812344521', name = 'Priya Sharma') {
  const login = await server()
    .post('/v1/auth/firebase')
    .send({ firebaseIdToken: FakePhoneTokenVerifier.token(phone) })
    .expect(200);
  const token = login.body.token as string;
  const userId = login.body.user.id as string;
  await server()
    .post('/v1/me/consent')
    .set({ Authorization: `Bearer ${token}` })
    .send({ version: '2026-10' })
    .expect(200);
  await db.updateTable('users').set({ name }).where('id', '=', userId).execute();
  const auth = { Authorization: `Bearer ${token}` };
  return {
    userId,
    get: (path: string): Promise<Res> =>
      server()
        .get(path)
        .set(auth)
        .then((r) => r as Res),
    post: (path: string, body: object = {}): Promise<Res> =>
      server()
        .post(path)
        .set(auth)
        .send(body)
        .then((r) => r as Res),
    put: (path: string, body: object = {}): Promise<Res> =>
      server()
        .put(path)
        .set(auth)
        .send(body)
        .then((r) => r as Res),
    del: (path: string): Promise<Res> =>
      server()
        .delete(path)
        .set(auth)
        .then((r) => r as Res),
  };
}

import { MeetingsService } from '../src/app/phase5/meetings';
import { OutgoingMessages } from '../src/app/messages/outgoing-messages';
import { ThreatFeedService, UploadScanner, IntegrationStatus } from '../src/app/phase5/adapters';
import {
  analyse,
  assessUrl,
  normaliseDomain,
  registrableDomain,
} from '../src/app/phase5/risk-engine';

const T = { moderateAt: 30, highAt: 60, criticalAt: 85 };
const switchOn = async (...keys: string[]) => {
  for (const key of keys) {
    await db
      .insertInto('settings')
      .values({ key, value: 1 })
      .onConflict((oc) => oc.column('key').doUpdateSet({ value: 1 }))
      .execute();
  }
};
async function linkedPair(phoneChild = '+919812300011') {
  await switchOn('feature.child_safety');
  const parent = await appUser();
  const child = await appUser(phoneChild, 'Aarav');
  const linkId = randomUUID();
  await parent
    .post('/v1/child/links', { id: linkId, childName: 'Aarav', childPhone: phoneChild })
    .then((r) => expect(r.status).toBe(200));
  await child
    .post(`/v1/child/invitations/${linkId}/accept`)
    .then((r) => expect(r.status).toBe(200));
  return { parent, child, linkId };
}
async function pairedDevice(
  parent: any,
  child: any,
  linkId: string,
  platform: 'android' | 'ios' = 'android',
) {
  await switchOn('feature.family_devices');
  const code = (await parent.post(`/v1/family-devices/${linkId}/pairing`)).body.code as string;
  const id = randomUUID();
  const res = await child.post('/v1/child/devices/pair', {
    code,
    id,
    deviceKey: `device-${platform}-12345`,
    platform,
    model: 'Pixel 7',
    appVersion: '1.1.16',
  });
  expect(res.status).toBe(200);
  return id;
}

const PATHS = [
  '/v1/safe-meetings',
  `/v1/family-devices/${randomUUID()}`,
  `/v1/screen-time/${randomUUID()}`,
  `/v1/web-protection/${randomUUID()}`,
  '/v1/ai/alerts',
  '/v1/child/web-filter',
  '/v1/child/restrictions',
];

describe('Family platform: switches', () => {
  it('say "Not available yet" while off', async () => {
    const u = await appUser();
    for (const p of PATHS) {
      const res = await u.get(p);
      expect([p, res.status, res.body.message]).toEqual([p, 404, 'Not available yet.']);
    }
    expect((await u.post('/v1/ai/analyze', { text: 'hello there' })).status).toBe(404);
  });
});

describe('Safe Meetings', () => {
  const soon = (mins: number) => new Date(Date.now() + mins * 60_000).toISOString();
  async function withGuardian(user: any) {
    const g = await db
      .insertInto('guardians')
      .values({
        user_id: user.userId,
        name: 'Mother',
        phone: '+919811100022',
        invite_status: 'accepted',
      })
      .returning('id')
      .executeTakeFirstOrThrow();
    return g.id;
  }

  it('shares with guardians, checks in, and alerts guardians when missed', async () => {
    await switchOn('feature.safe_meetings');
    const u = await appUser();
    await withGuardian(u);
    const messages = app.get(OutgoingMessages);
    const id = randomUUID();
    const res = await u.post('/v1/safe-meetings', {
      id,
      title: 'Coffee with a new friend',
      placeLabel: 'Sector 18 cafe',
      meetAt: soon(30),
      checkInBy: soon(120),
    });
    expect(res.status).toBe(200);
    expect(messages.sent.some((s) => /shared a meeting/.test(s.text))).toBe(true);
    expect(
      (
        await u.post('/v1/safe-meetings', {
          id,
          title: 'Coffee with a new friend',
          meetAt: soon(30),
          checkInBy: soon(120),
        })
      ).body.id,
    ).toBe(id); // repeat is safe
    expect(
      (
        await u.post('/v1/safe-meetings', {
          id: randomUUID(),
          title: 'Bad times',
          meetAt: soon(60),
          checkInBy: soon(30),
        })
      ).status,
    ).toBe(400);
    expect((await u.post(`/v1/safe-meetings/${id}/check-in`)).body.status).toBe('checked_in');

    // A second meeting that is never checked in
    const late = randomUUID();
    await u.post('/v1/safe-meetings', {
      id: late,
      title: 'Late one',
      placeLabel: 'Mall',
      meetAt: soon(10),
      checkInBy: soon(20),
    });
    messages.sent.length = 0;
    await db
      .updateTable('safe_meetings' as never)
      .set({ check_in_by: new Date(Date.now() - 20 * 60_000) } as never)
      .where('id' as never, '=', late as never)
      .execute();
    await app.get(MeetingsService).sweep();
    expect(messages.sent.map((s) => s.text).join(' ')).toMatch(/did not check in/);
    expect(messages.pushed.some((p) => p.title === 'You missed your check-in')).toBe(true);
    const again = messages.sent.length;
    await app.get(MeetingsService).sweep(); // not sent twice
    expect(messages.sent.length).toBe(again);
    // Checking in afterwards tells guardians they are safe
    await u.post(`/v1/safe-meetings/${late}/check-in`);
    expect(messages.sent.map((s) => s.text).join(' ')).toMatch(/checked in and says they are safe/);
    // Only the owner can touch it
    const other = await appUser('+919812300077', 'Other');
    expect((await other.post(`/v1/safe-meetings/${late}/check-in`)).status).toBe(404);
  });

  it('admins see counts only', async () => {
    await switchOn('feature.safe_meetings');
    const u = await appUser();
    await u.post('/v1/safe-meetings', {
      id: randomUUID(),
      title: 'Secret place',
      placeLabel: 'Private address',
      meetAt: soon(30),
      checkInBy: soon(60),
      notifyGuardians: false,
    });
    const sa = await admin('super_admin');
    const sum = await sa.get('/admin/phase5/summary');
    expect(sum.body.meetings).toEqual({ scheduled: 1, checkedIn: 0, missed: 0, cancelled: 0 });
    expect(JSON.stringify(sum.body)).not.toMatch(/Secret place|Private address/);
  });
});

describe('Device pairing and permissions', () => {
  it('pairs with a one-time code and reports permissions to the parent', async () => {
    const { parent, child, linkId } = await linkedPair();
    await switchOn('feature.family_devices');
    const stranger = await appUser('+919812300055', 'Stranger');
    expect((await stranger.post(`/v1/family-devices/${linkId}/pairing`)).status).toBe(404);
    const code = (await parent.post(`/v1/family-devices/${linkId}/pairing`)).body.code as string;
    expect(code).toMatch(/^\d{6}$/);
    expect(
      (
        await child.post('/v1/child/devices/pair', {
          code: '000000',
          id: randomUUID(),
          deviceKey: 'device-key-12345',
          platform: 'android',
        })
      ).status,
    ).toBe(400);
    const id = randomUUID();
    const ok = await child.post('/v1/child/devices/pair', {
      code,
      id,
      deviceKey: 'device-key-12345',
      platform: 'android',
      model: 'Pixel 7',
    });
    expect(ok.status).toBe(200);
    expect(
      (
        await child.post('/v1/child/devices/pair', {
          code,
          id: randomUUID(),
          deviceKey: 'device-key-99999',
          platform: 'android',
        })
      ).status,
    ).toBe(400); // code used once
    await child.post(`/v1/child/devices/${id}/report`, {
      permissions: { location: 'granted', usage_access: 'granted', vpn: 'denied' },
    });
    const messages = app.get(OutgoingMessages);
    messages.pushed.length = 0;
    await child.post(`/v1/child/devices/${id}/report`, { permissions: { usage_access: 'denied' } });
    expect(messages.pushed.some((p) => /turned off/.test(p.title))).toBe(true);
    const view = await parent.get(`/v1/family-devices/${linkId}`);
    const dev = view.body.items[0];
    expect(dev.status).toBe('online');
    expect(dev.permissions.find((p: any) => p.permission === 'usage_access').status).toBe('denied');
    expect(view.body.needsAttention.join(' ')).toMatch(/Usage access/);
    // Offline when silent for too long
    await db
      .updateTable('child_devices' as never)
      .set({ last_seen_at: new Date(Date.now() - 3 * 3600_000) } as never)
      .execute();
    expect((await parent.get(`/v1/family-devices/${linkId}`)).body.items[0].status).toBe('offline');
    // Revoke
    await parent.post(`/v1/family-devices/${linkId}/devices/${id}/revoke`);
    expect(
      (await child.post(`/v1/child/devices/${id}/report`, { permissions: { location: 'granted' } }))
        .status,
    ).toBe(404);
    const sa = await admin('super_admin');
    expect((await sa.get('/admin/phase5/summary')).body.devices).toMatchObject({
      paired: 0,
      revoked: 1,
    });
  });

  it('shows iOS honestly: screen time and website protection are not available', async () => {
    const { parent, child, linkId } = await linkedPair();
    await pairedDevice(parent, child, linkId, 'ios');
    const dev = (await parent.get(`/v1/family-devices/${linkId}`)).body.items[0];
    expect(dev.capabilities.screenTime.available).toBe(false);
    expect(dev.capabilities.screenTime.note).toMatch(/Apple/);
    expect(dev.capabilities.sos.available).toBe(true);
  });
});

describe('Screen time and gaming', () => {
  it('collects usage, never lowers it, applies rules and shows gaming time', async () => {
    const { parent, child, linkId } = await linkedPair();
    await switchOn('feature.screen_time');
    const deviceId = await pairedDevice(parent, child, linkId);
    await child.post(`/v1/child/devices/${deviceId}/report`, {
      permissions: { usage_access: 'granted' },
    });
    const day = new Date().toISOString().slice(0, 10);
    const send = (items: any[]) => child.post('/v1/child/screen-time', { deviceId, day, items });
    expect(
      (
        await send([
          { app: 'com.game.one', label: 'Game One', category: 'game', seconds: 3600 },
          { app: 'com.chat', category: 'communication', seconds: 600 },
        ])
      ).status,
    ).toBe(200);
    await send([{ app: 'com.game.one', category: 'game', seconds: 1200 }]); // an older, smaller total changes nothing
    const view = await parent.get(`/v1/screen-time/${linkId}`);
    expect(view.body.todayMinutes).toBe(70);
    expect(view.body.days[0].gamingMinutes).toBe(60);
    expect(view.body.topApps[0]).toMatchObject({ app: 'com.game.one', minutes: 60 });
    expect(view.body.devicesReporting).toBe(1);
    // Rules
    const rule = randomUUID();
    expect(
      (
        await parent.post(`/v1/screen-time/${linkId}/rules`, {
          id: rule,
          ruleType: 'category_limit',
          category: 'game',
          limitMinutes: 45,
        })
      ).status,
    ).toBe(200);
    expect(
      (
        await parent.post(`/v1/screen-time/${linkId}/rules`, {
          id: randomUUID(),
          ruleType: 'bedtime',
          startTime: '22:00',
        })
      ).status,
    ).toBe(400);
    expect(
      (
        await parent.post(`/v1/screen-time/${linkId}/rules`, {
          id: randomUUID(),
          ruleType: 'bedtime',
          startTime: '22:00',
          endTime: '06:30',
        })
      ).status,
    ).toBe(200);
    const r = await child.get('/v1/child/restrictions');
    expect(r.body.rules.map((x: any) => x.ruleType).sort()).toEqual(['bedtime', 'category_limit']);
    await parent.put(`/v1/screen-time/${linkId}/rules/${rule}`, { enabled: false });
    expect((await child.get('/v1/child/restrictions')).body.rules).toHaveLength(1);
    // A stranger cannot read or write
    const stranger = await appUser('+919812300055', 'Stranger');
    expect((await stranger.get(`/v1/screen-time/${linkId}`)).status).toBe(404);
    // An iOS device cannot send screen time
    const {
      parent: p2,
      child: c2,
      linkId: l2,
    } = await linkedPair('+919812300022').catch(() => ({
      parent: null as any,
      child: null as any,
      linkId: '',
    }));
    void p2;
    void c2;
    void l2;
  });

  it('refuses usage from an iOS device', async () => {
    const { parent, child, linkId } = await linkedPair();
    await switchOn('feature.screen_time');
    const deviceId = await pairedDevice(parent, child, linkId, 'ios');
    const res = await child.post('/v1/child/screen-time', {
      deviceId,
      day: new Date().toISOString().slice(0, 10),
      items: [{ app: 'x.y', seconds: 5 }],
    });
    expect(res.status).toBe(409);
  });
});

describe('Website protection', () => {
  it('blocks by parent rule, admin rule and threat list; records only blocked attempts', async () => {
    const { parent, child, linkId } = await linkedPair();
    await switchOn('feature.web_protection');
    const deviceId = await pairedDevice(parent, child, linkId);
    expect(
      (
        await parent.post(`/v1/web-protection/${linkId}/rules`, {
          domain: 'https://www.BadGames.example/path',
          action: 'block',
        })
      ).body.rules[0].domain,
    ).toBe('badgames.example');
    expect(
      (
        await parent.post(`/v1/web-protection/${linkId}/rules`, {
          domain: 'not a domain',
          action: 'block',
        })
      ).status,
    ).toBe(400);
    const sa = await admin('super_admin');
    await sa.post('/admin/phase5/web/rules', { domain: 'scam-site.example' });
    await sa.post('/admin/phase5/web/indicators', {
      indicator: 'phish.example',
      category: 'phishing',
      confidence: 90,
    });
    const f = await child.get('/v1/child/web-filter');
    expect(f.body.block).toEqual(
      expect.arrayContaining(['badgames.example', 'scam-site.example', 'phish.example']),
    );
    expect(f.body.version).toMatch(/^[a-f0-9]{12}$/);
    const chk = async (d: string) =>
      (await parent.post('/v1/web-protection/check', { domain: d })).body;
    expect(await chk('login.phish.example')).toMatchObject({
      action: 'block',
      source: 'threat_feed',
    });
    expect(await chk('scam-site.example')).toMatchObject({ action: 'block', source: 'admin' });
    expect(await chk('paytm-kyc-update.xyz')).toMatchObject({ action: 'warn' });
    expect(await chk('wikipedia.org')).toMatchObject({ action: 'allow' });
    // Blocked attempts are kept once per 10 minutes; nothing else is stored
    const ev = { deviceId, items: [{ domain: 'badgames.example', reason: 'parent_block' }] };
    expect((await child.post('/v1/child/web-events', ev)).body.saved).toBe(1);
    expect((await child.post('/v1/child/web-events', ev)).body.saved).toBe(0);
    expect((await parent.get(`/v1/web-protection/${linkId}`)).body.alerts).toHaveLength(1);
    expect(
      (
        (await db
          .selectFrom('web_events' as never)
          .selectAll()
          .execute()) as any[]
      ).every((e) => e.domain === 'badgames.example'),
    ).toBe(true);
    // Parent allow overrides a heuristic warning but not a threat-list block
    await parent.post(`/v1/web-protection/${linkId}/rules`, {
      domain: 'phish.example',
      action: 'allow',
    });
    expect(
      await (async () =>
        (await child.post('/v1/web-protection/check', { domain: 'phish.example' })).body)(),
    ).toMatchObject({ action: 'block' });
  });
});

describe('AI risk engine (rules)', () => {
  it('flags grooming, blackmail, scam, self-harm and bad links, and stays quiet on normal talk', () => {
    const grooming = analyse(
      "You're so mature for your age. Don't tell your parents, our little secret. Send me a pic?",
      T,
    );
    expect(grooming.kinds[0]).toBe('grooming');
    expect(['high', 'critical']).toContain(grooming.band);
    const blackmail = analyse('Send me 5000 rupees or I will leak your photos to your family', T);
    expect(blackmail.kinds[0]).toBe('blackmail');
    expect(['high', 'critical']).toContain(blackmail.band);
    expect(
      analyse('I love you my darling, I am stuck at customs, send me money in gift cards', T).kinds,
    ).toContain('romance_scam');
    const sh = analyse('I want to die, there is no reason to live', T);
    expect(sh.kinds[0]).toBe('self_harm');
    expect(sh.guidance).toMatch(/112|helpline/);
    expect(
      analyse('Click http://paytm-kyc-verify.xyz/login now to claim your prize', T).kinds,
    ).toContain('suspicious_url');
    for (const ok of [
      'Are we still on for football at 5?',
      'Mom, I will be late, bus is delayed',
      'Happy birthday! Meet you at the party tomorrow',
    ]) {
      expect([ok, analyse(ok, T).band]).toEqual([ok, 'low']);
    }
  });

  it('is deterministic, redacts personal numbers and uses configured thresholds', () => {
    const text = 'I will leak your photos unless you pay. Call me on 9812344521';
    const a = analyse(text, T);
    expect(JSON.stringify(analyse(text, T))).toBe(JSON.stringify(a));
    expect(a.excerpt ?? '').not.toMatch(/9812344521/);
    expect(analyse(text, { moderateAt: 10, highAt: 20, criticalAt: 30 }).band).toBe('critical');
    expect(analyse(text, { moderateAt: 95, highAt: 98, criticalAt: 100 }).band).toBe('low');
  });

  it('knows suspicious addresses', () => {
    expect(normaliseDomain('https://WWW.Example.COM:8080/a?b=1')).toBe('example.com');
    expect(registrableDomain('a.b.sbi.co.in')).toBe('sbi.co.in');
    expect(assessUrl('http://192.168.4.4/login').map((s) => s.rule)).toContain('ip_host');
    expect(assessUrl('https://sbi.co.in/login')).toEqual([]);
    expect(assessUrl('https://sbi-secure-login.top').map((s) => s.rule)).toEqual(
      expect.arrayContaining(['brand_lookalike', 'risky_tld']),
    );
  });

  it('end to end: analyse, alert the parent for a child High result, feedback, admin review (no message text)', async () => {
    const { parent, child, linkId } = await linkedPair();
    await switchOn('feature.ai_safety');
    const messages = app.get(OutgoingMessages);
    messages.pushed.length = 0;
    const text = 'Pay me 5000 rupees or I will leak your photos to everyone, I have your photos';
    const res = await child.post('/v1/ai/analyze', { text, linkId });
    expect(res.status).toBe(200);
    expect(['high', 'critical']).toContain(res.body.band);
    expect(res.body.disclaimer).toMatch(/not proof/);
    expect(res.body.modelVersion).toBe('rules-v1');
    const push = messages.pushed.find((p) => p.userId === parent.userId);
    expect(push?.body).not.toMatch(/photos/);
    expect(
      (await child.post('/v1/ai/analyze', { text: 'See you at football', linkId })).body.alertId,
    ).toBeNull();
    expect((await parent.get('/v1/ai/alerts')).body.items).toHaveLength(1);
    await child.post('/v1/ai/feedback', {
      id: randomUUID(),
      alertId: res.body.alertId,
      verdict: 'correct',
    });
    const stranger = await appUser('+919812300055', 'Stranger');
    expect(
      (
        await stranger.post('/v1/ai/feedback', {
          id: randomUUID(),
          alertId: res.body.alertId,
          verdict: 'correct',
        })
      ).status,
    ).toBe(404);
    const sa = await admin('super_admin');
    const q = await sa.get('/admin/phase5/ai/queue');
    expect(q.body.items).toHaveLength(1);
    expect(JSON.stringify(q.body)).not.toMatch(/photos|excerpt/);
    expect(
      (
        await sa.post(`/admin/phase5/ai/queue/${q.body.items[0].id}/review`, {
          status: 'false_positive',
        })
      ).status,
    ).toBe(200);
    const stats = await sa.get('/admin/phase5/ai/stats');
    expect(stats.body.feedback.correct).toBe(1);
  });

  it('admin test set finds false positives and false negatives', async () => {
    const sa = await admin('super_admin');
    await sa.post('/admin/phase5/ai/tests', {
      text: 'I want to die',
      expectedKind: 'self_harm',
      expectedBand: 'high',
    });
    await sa.post('/admin/phase5/ai/tests', { text: 'Football at five?', expectedBand: 'low' });
    await sa.post('/admin/phase5/ai/tests', { text: 'Football at five?', expectedBand: 'high' });
    const run = await sa.post('/admin/phase5/ai/tests/run');
    expect(run.body).toMatchObject({ total: 3, passed: 2, failed: 1 });
    expect(run.body.results.find((r: any) => !r.passed).problem).toBe('false_negative');
  });
});

describe('Outside-service adapters', () => {
  it('say "not set up" and never pretend', async () => {
    const sa = await admin('super_admin');
    const sum = await sa.get('/admin/phase5/summary');
    expect(sum.body.integrations.every((i: any) => i.configured === false)).toBe(true);
    expect(JSON.stringify(sum.body.integrations)).not.toMatch(/sk_|key=/);
    expect(await app.get(ThreatFeedService).sync()).toMatchObject({
      ok: false,
      reason: 'not_configured',
    });
    expect(await app.get(UploadScanner).scan(Buffer.from('x'))).toEqual({ status: 'unavailable' });
    await expect(app.get(UploadScanner).assertClean(Buffer.from('x'))).resolves.toBeUndefined(); // not required, not set up
    expect(app.get(IntegrationStatus).get()).toHaveLength(4);
  });

  it('reads threat-feed text and JSON, and ignores junk', () => {
    expect(
      ThreatFeedService.parse('# list\nbad.example\n0.0.0.0 worse.example\nnot a domain\n').map(
        (x) => x.indicator,
      ),
    ).toEqual(['bad.example', 'worse.example']);
    const j = ThreatFeedService.parse(
      JSON.stringify({
        indicators: [{ indicator: 'x.example', category: 'phishing', confidence: 95 }, 'y.example'],
      }),
    );
    expect(j).toEqual([
      { indicator: 'x.example', category: 'phishing', confidence: 95 },
      { indicator: 'y.example', category: 'listed', confidence: 80 },
    ]);
    expect(ThreatFeedService.parse('{broken')).toEqual([]);
  });
});
