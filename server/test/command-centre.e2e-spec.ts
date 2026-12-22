import { randomUUID } from 'node:crypto';
import type { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import Redis from 'ioredis';
import { sql, type Kysely } from 'kysely';
import request, { type Response } from 'supertest';
import type { App } from 'supertest/types';
import { configureApp } from '../src/app-setup';
import { AppModule } from '../src/app.module';
import { hashPassword } from '../src/auth/password';
import { ENV } from '../src/config/env.module';
import { activeConnections, validateEnv, type Env } from '../src/config/env.schema';
import type { Database } from '../src/database/types';
import { openTestDatabase, resetTestDatabase } from './test-database';

// Command Centre: operators made by a Super Admin, the live queue, cases, closure, shifts, audit.
// Temporary records exist only in the test database.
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

class Client {
  cookie?: string;
  constructor(private readonly origin: string) {}
  get(path: string): Promise<Response> {
    let req = request(app.getHttpServer() as App).get(path);
    if (this.cookie) req = req.set('Cookie', this.cookie);
    return req.then((r) => r);
  }
  async post(path: string, body: object = {}, origin = this.origin): Promise<Response> {
    let req = request(app.getHttpServer() as App)
      .post(path)
      .set('Origin', origin);
    if (this.cookie) req = req.set('Cookie', this.cookie);
    const res = await req.send(body);
    const setCookie = res.headers['set-cookie'] as unknown as string[] | undefined;
    if (setCookie) this.cookie = setCookie[0].split(';')[0];
    return res;
  }
}

const switchOn = () =>
  db.insertInto('settings').values({ key: 'feature.command_centre', value: 1 }).execute();

async function superAdmin(): Promise<Client> {
  await db
    .insertInto('admins')
    .values({
      name: 'Anjali',
      email: 'sa@example.test',
      role: 'super_admin',
      password_hash: await hashPassword(PASSWORD),
    })
    .execute();
  const c = new Client(env.ADMIN_PANEL_ORIGIN);
  expect(
    (await c.post('/admin/auth/login', { email: 'sa@example.test', password: PASSWORD })).status,
  ).toBe(200);
  return c;
}

/** Creates an operator as the Super Admin and signs in with the temporary password. */
async function operator(
  admin: Client,
  loginId: string,
  role: 'operator' | 'supervisor' | 'auditor',
  finish = true,
) {
  const created = await admin.post('/admin/command-centre/operators', {
    loginId,
    name: `Name ${loginId}`,
    role,
  });
  expect(created.status).toBe(201);
  const temp = (created.body as { temporaryPassword: string }).temporaryPassword;
  const c = new Client(env.COMMAND_CENTRE_ORIGIN);
  const login = await c.post('/cc/auth/login', { loginId, password: temp });
  expect(login.status).toBe(200);
  if (finish) {
    expect(
      (
        await c.post('/cc/auth/change-password', {
          currentPassword: temp,
          newPassword: `${PASSWORD}-Zx9`,
        })
      ).status,
    ).toBe(200);
  }
  return { c, temp };
}

const ago = (m: number) => new Date(Date.now() - m * 60_000);
const point = sql<string>`ST_MakePoint(77.3123, 28.5678)::geography`;

async function user(phone = '+919800000001') {
  return (
    await db
      .insertInto('users')
      .values({ phone, name: 'Priya Sharma' })
      .returning('id')
      .executeTakeFirstOrThrow()
  ).id;
}

async function sos(
  userId: string,
  minutesAgo: number,
  opts: { status?: 'active' | 'ended'; withLocation?: boolean; isTest?: boolean } = {},
) {
  const id = randomUUID();
  await db
    .insertInto('sos_events')
    .values({
      id,
      user_id: userId,
      trigger: 'button',
      started_at: ago(minutesAgo),
      is_test: opts.isTest ?? false,
    })
    .execute();
  if (opts.withLocation !== false) {
    await db
      .insertInto('location_points')
      .values({
        user_id: userId,
        sos_event_id: id,
        location: point,
        recorded_at: ago(0.2),
        accuracy_m: 12,
        battery_pct: 50,
        network: '4G',
      })
      .execute();
  }
  if (opts.status === 'ended') {
    await sql`UPDATE sos_events SET status = 'ended', ended_at = now(), end_reason = 'safe' WHERE id = ${id}`.execute(
      db,
    );
  }
  return id;
}

async function guardianResponding(userId: string, sosId: string) {
  const g = (
    await db
      .insertInto('guardians')
      .values({ user_id: userId, name: 'G', phone: '+919800000003', invite_status: 'accepted' })
      .returning('id')
      .executeTakeFirstOrThrow()
  ).id;
  await db
    .insertInto('guardian_links')
    .values({
      sos_event_id: sosId,
      guardian_id: g,
      token_hash: randomUUID(),
      expires_at: ago(-60),
      responding_at: ago(0.5),
    })
    .execute();
}

type Row = {
  id: string;
  priority: string;
  phone: string | null;
  alerts: string[];
  owner: { name: string } | null;
  closed: { outcome: string } | null;
};
type Queue = { counts: Record<string, number>; rows: Row[] };

describe('switch and operator accounts', () => {
  it('is off by default: the website API answers "Not available yet"', async () => {
    const c = new Client(env.COMMAND_CENTRE_ORIGIN);
    expect((await c.post('/cc/auth/login', { loginId: 'op.one', password: 'x' })).status).toBe(404);
  });

  it('only a Super Admin can add operators; the temporary password is shown once and must be changed', async () => {
    await switchOn();
    await db
      .insertInto('admins')
      .values({
        name: 'Support',
        email: 'sup@example.test',
        role: 'support_admin',
        password_hash: await hashPassword(PASSWORD),
      })
      .execute();
    const support = new Client(env.ADMIN_PANEL_ORIGIN);
    await support.post('/admin/auth/login', { email: 'sup@example.test', password: PASSWORD });
    expect(
      (
        await support.post('/admin/command-centre/operators', {
          loginId: 'op.one',
          name: 'Operator One',
          role: 'operator',
        })
      ).status,
    ).toBe(403);

    const admin = await superAdmin();
    const { c, temp } = await operator(admin, 'op.one', 'operator', false);
    expect(temp).toHaveLength(20);
    // Until the password is changed, nothing else works.
    expect((await c.get('/cc/queue')).status).toBe(401);
    expect((await c.get('/cc/me')).body).toMatchObject({ mustChangePassword: true });
    expect(
      (await c.post('/cc/auth/change-password', { currentPassword: temp, newPassword: 'short' }))
        .status,
    ).toBe(400);
    expect(
      (
        await c.post('/cc/auth/change-password', {
          currentPassword: temp,
          newPassword: `${PASSWORD}-new`,
        })
      ).status,
    ).toBe(200);
    expect((await c.get('/cc/queue')).status).toBe(200);

    // The list never contains a password or hash; a duplicate ID is refused.
    const list = (await admin.get('/admin/command-centre/operators')).body as Record<
      string,
      unknown
    >[];
    expect(list).toHaveLength(1);
    expect(JSON.stringify(list)).not.toMatch(/password_hash|scrypt/);
    expect(
      (
        await admin.post('/admin/command-centre/operators', {
          loginId: 'op.one',
          name: 'Again',
          role: 'operator',
        })
      ).status,
    ).toBe(409);
  });

  it('locks after 5 wrong passwords, with the same message as any other failure', async () => {
    await switchOn();
    const admin = await superAdmin();
    const { temp } = await operator(admin, 'op.one', 'operator', false);
    const c = new Client(env.COMMAND_CENTRE_ORIGIN);
    for (let i = 0; i < 5; i++) {
      const r = await c.post('/cc/auth/login', {
        loginId: 'op.one',
        password: 'wrong-password-123',
      });
      expect(r.status).toBe(401);
    }
    const locked = await c.post('/cc/auth/login', { loginId: 'op.one', password: temp });
    expect(locked.status).toBe(401);
    const unknown = await c.post('/cc/auth/login', { loginId: 'nobody.here', password: temp });
    expect((locked.body as { message: string }).message).toBe(
      (unknown.body as { message: string }).message,
    );
  });

  it('disabling an operator ends their session at once; reset makes a new temporary password', async () => {
    await switchOn();
    const admin = await superAdmin();
    const { c } = await operator(admin, 'op.one', 'operator');
    const id = ((await admin.get('/admin/command-centre/operators')).body as { id: string }[])[0]
      .id;
    expect((await c.get('/cc/queue')).status).toBe(200);
    expect((await admin.post(`/admin/command-centre/operators/${id}/disable`)).status).toBe(204);
    expect((await c.get('/cc/queue')).status).toBe(401);
    expect((await admin.post(`/admin/command-centre/operators/${id}/enable`)).status).toBe(204);
    const reset = await admin.post(`/admin/command-centre/operators/${id}/reset-password`);
    expect((reset.body as { temporaryPassword: string }).temporaryPassword).toHaveLength(20);
    const names = (await db.selectFrom('audit_log').select('action').execute()).map(
      (r) => r.action,
    );
    expect(names).toEqual(
      expect.arrayContaining([
        'cc_operator.created',
        'cc_operator.disabled',
        'cc_operator.enabled',
        'cc_operator.password_reset',
      ]),
    );
  });

  it('changes must come from the Command Centre website address', async () => {
    await switchOn();
    const admin = await superAdmin();
    const { c } = await operator(admin, 'op.one', 'operator');
    const sosId = await sos(await user(), 1);
    expect((await c.post(`/cc/cases/${sosId}/claim`, {}, env.ADMIN_PANEL_ORIGIN)).status).toBe(403);
    expect((await c.post(`/cc/cases/${sosId}/claim`, {}, 'https://evil.example')).status).toBe(403);
  });
});

describe('queue and cases', () => {
  it('nothing happening: empty queue, no invented data', async () => {
    await switchOn();
    const { c } = await operator(await superAdmin(), 'op.one', 'operator');
    const q = (await c.get('/cc/queue')).body as Queue;
    expect(q.rows).toEqual([]);
    expect(q.counts).toMatchObject({ activeSos: 0, critical: 0, awaitingClosure: 0 });
    expect(((await c.get('/cc/map')).body as { pins: unknown[] }).pins).toEqual([]);
  });

  it('shows masked phones, flags a user with no guardians as critical, and puts TEST SOS last', async () => {
    await switchOn();
    const { c } = await operator(await superAdmin(), 'op.one', 'operator');
    const u = await user();
    const real = await sos(u, 1);
    const test = await sos(await user('+919800000002'), 30, { isTest: true });
    const q = (await c.get('/cc/queue')).body as Queue;
    expect(q.rows.map((r) => r.id)).toEqual([real, test]);
    expect(q.rows[0]).toMatchObject({ priority: 'critical', phone: '+91 98•• ••0001' });
    expect(q.rows[0].alerts).toContain('no_guardian');
    expect(JSON.stringify(q)).not.toContain('+919800000001');
    expect(q.counts.activeSos).toBe(1); // the TEST SOS is not counted
  });

  it('every case has a running number (CC-0001, CC-0002 ...), in the order the SOS started', async () => {
    await switchOn();
    const { c } = await operator(await superAdmin(), 'sup.one', 'supervisor');
    const first = await sos(await user(), 30);
    const second = await sos(await user('+919800000002'), 5);
    const q = (await c.get('/cc/queue')).body as Queue;
    const no = (id: string) =>
      (q.rows.find((r) => r.id === id) as unknown as { caseNo: number }).caseNo;
    expect(no(second)).toBe(no(first) + 1);
    const pins = (await c.get('/cc/map')).body as { pins: { id: string; caseNo: number }[] };
    expect(pins.pins.find((p) => p.id === first)?.caseNo).toBe(no(first));
    await c.get(`/cc/cases/${first}`);
    const log = (await c.get('/cc/audit')).body as { entries: { case_no: number | null }[] };
    expect(log.entries.find((e) => e.case_no !== null)?.case_no).toBe(no(first));
  });

  it('an active SOS shows live coordinates; an ended one shows none (rule 6)', async () => {
    await switchOn();
    const { c } = await operator(await superAdmin(), 'op.one', 'operator');
    const u = await user();
    const live = await sos(u, 1);
    const ended = await sos(await user('+919800000002'), 20, { status: 'ended' });
    const a = (await c.get(`/cc/cases/${live}`)).body as {
      location: { lat: number; lng: number } | null;
      user: { name: string; phone: string };
    };
    expect(a.location?.lat).toBeCloseTo(28.5678, 3);
    expect(a.user).toEqual({ name: 'Priya Sharma', phone: '+91 98•• ••0001' });
    const b = (await c.get(`/cc/cases/${ended}`)).body as { location: unknown; alerts: string[] };
    expect(b.location).toBeNull();
    expect(b.alerts).toContain('awaiting_closure');
    expect(
      ((await c.get('/cc/map')).body as { pins: { id: string }[] }).pins.map((p) => p.id),
    ).toEqual([live]);
  });

  it('claim, note, close with a reason: the SOS record never changes; reopen needs a reason', async () => {
    await switchOn();
    const admin = await superAdmin();
    const one = (await operator(admin, 'op.one', 'operator')).c;
    const two = (await operator(admin, 'op.two', 'operator')).c;
    const u = await user();
    const id = await sos(u, 3);
    await guardianResponding(u, id);

    expect((await one.post(`/cc/cases/${id}/claim`)).status).toBe(204);
    expect((await two.post(`/cc/cases/${id}/claim`)).status).toBe(409); // already taken
    expect(
      (await two.post(`/cc/cases/${id}/close`, { outcome: 'resolved', summary: 'ok ok ok' }))
        .status,
    ).toBe(409);
    expect(
      (await one.post(`/cc/cases/${id}/notes`, { body: 'Called the user, no answer.' })).status,
    ).toBe(204);
    expect((await one.post(`/cc/cases/${id}/close`, { outcome: 'resolved' })).status).toBe(400); // summary needed
    // The user's SOS is still running: closing the case would hide a live emergency.
    expect(
      (await one.post(`/cc/cases/${id}/close`, { outcome: 'resolved', summary: 'too early' }))
        .status,
    ).toBe(409);
    await db
      .updateTable('sos_events')
      .set({ status: 'ended', ended_at: new Date() })
      .where('id', '=', id)
      .execute();
    const before = await db
      .selectFrom('sos_events')
      .selectAll()
      .where('id', '=', id)
      .executeTakeFirstOrThrow();
    expect(
      (
        await one.post(`/cc/cases/${id}/close`, {
          outcome: 'called_112',
          summary: 'Guardian reached the user; 112 informed.',
        })
      ).status,
    ).toBe(204);
    const after = await db
      .selectFrom('sos_events')
      .selectAll()
      .where('id', '=', id)
      .executeTakeFirstOrThrow();
    expect(after.status).toBe(before.status); // closing never edits the SOS (rule 5)
    expect(after.ended_at).toBe(before.ended_at);

    const open = (await one.get('/cc/queue')).body as Queue;
    expect(open.rows).toEqual([]);
    const closed = (await one.get('/cc/queue?view=closed')).body as Queue;
    expect(closed.rows[0]).toMatchObject({ id, closed: { outcome: 'called_112' } });

    expect((await one.post(`/cc/cases/${id}/reopen`, {})).status).toBe(400);
    expect(
      (await one.post(`/cc/cases/${id}/reopen`, { reason: 'User called back asking for help' }))
        .status,
    ).toBe(204);
    expect(((await one.get('/cc/queue')).body as Queue).rows.map((r) => r.id)).toEqual([id]);

    const detail = (await one.get(`/cc/cases/${id}`)).body as {
      timeline: { source: string; text: string }[];
      notes: unknown[];
    };
    expect(detail.notes).toHaveLength(1);
    expect(detail.timeline.map((t) => t.text).join('|')).toMatch(
      /took this case.*added a note.*closed the case: called 112.*reopened/,
    );
  });

  it('an auditor can look but not act; a supervisor can take over a case', async () => {
    await switchOn();
    const admin = await superAdmin();
    const op = (await operator(admin, 'op.one', 'operator')).c;
    const auditor = (await operator(admin, 'aud.one', 'auditor')).c;
    const sup = (await operator(admin, 'sup.one', 'supervisor')).c;
    const id = await sos(await user(), 1);
    expect((await auditor.get(`/cc/cases/${id}`)).status).toBe(200);
    expect((await auditor.post(`/cc/cases/${id}/claim`)).status).toBe(403);
    expect((await op.get('/cc/reports/summary')).status).toBe(403);
    expect((await op.get('/cc/audit')).status).toBe(403);
    expect((await op.post(`/cc/cases/${id}/claim`)).status).toBe(204);
    expect((await sup.post(`/cc/cases/${id}/claim`)).status).toBe(204);
    expect((await auditor.get('/cc/reports/summary')).status).toBe(200);
  });
});

describe('shifts, handover and the audit log', () => {
  it('ending a shift needs a handover note, returns taken cases to the queue and waits for acknowledgement', async () => {
    await switchOn();
    const admin = await superAdmin();
    const one = (await operator(admin, 'op.one', 'operator')).c;
    const two = (await operator(admin, 'op.two', 'operator')).c;
    const id = await sos(await user(), 1);
    expect((await one.post('/cc/shifts/start')).status).toBe(204);
    expect((await one.post('/cc/shifts/start')).status).toBe(409);
    await one.post(`/cc/cases/${id}/claim`);
    expect((await one.post('/cc/shifts/end', {})).status).toBe(400);
    expect(
      (await one.post('/cc/shifts/end', { note: 'Case open: no guardian answer yet.' })).status,
    ).toBe(204);
    expect(((await two.get('/cc/queue')).body as Queue).rows[0].owner).toBeNull();
    const state = (await two.get('/cc/shifts')).body as {
      handovers: { id: string; note: string }[];
    };
    expect(state.handovers).toHaveLength(1);
    expect((await two.post(`/cc/handovers/${state.handovers[0].id}/acknowledge`)).status).toBe(204);
    expect(((await two.get('/cc/shifts')).body as { handovers: unknown[] }).handovers).toEqual([]);
  });

  it('opening the queue or a case is logged; background refreshes are not; the log cannot be changed', async () => {
    await switchOn();
    const admin = await superAdmin();
    const sup = (await operator(admin, 'sup.one', 'supervisor')).c;
    const id = await sos(await user(), 1);
    await sup.get('/cc/queue');
    await sup.get('/cc/queue?refresh=1');
    await sup.get(`/cc/cases/${id}`);
    await sup.get(`/cc/cases/${id}?refresh=1`);
    const rows = await db
      .selectFrom('cc_audit_log')
      .select(['action', 'target_id'])
      .orderBy('id')
      .execute();
    expect(rows.filter((r) => r.action === 'cc.queue_viewed')).toHaveLength(1);
    expect(rows.filter((r) => r.action === 'cc.case_viewed')).toEqual([
      { action: 'cc.case_viewed', target_id: id },
    ]);
    expect(rows.map((r) => r.action)).toEqual(
      expect.arrayContaining(['cc_auth.login_succeeded', 'cc_auth.password_changed']),
    );
    await expect(sql`UPDATE cc_audit_log SET action = 'x'`.execute(db)).rejects.toThrow(
      /append-only/,
    );
    await expect(sql`DELETE FROM cc_audit_log`.execute(db)).rejects.toThrow(/append-only/);
    const page = (await sup.get('/cc/audit')).body as { entries: { action: string }[] };
    expect(page.entries.length).toBeGreaterThan(3);
  });

  it('an operator cannot reach any admin panel route with their Command Centre session', async () => {
    await switchOn();
    const { c } = await operator(await superAdmin(), 'op.one', 'operator');
    expect((await c.get('/admin/live')).status).toBe(401);
    expect((await c.get('/admin/command-centre/operators')).status).toBe(401);
  });
});
