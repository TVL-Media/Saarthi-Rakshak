import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import type { INestApplication } from '@nestjs/common';
import { Test } from '@nestjs/testing';
import request from 'supertest';
import type { App } from 'supertest/types';
import { configureApp } from '../src/app-setup';
import { AppModule } from '../src/app.module';
import { validateEnv } from '../src/config/env.schema';
import { serveWeb } from '../src/web/serve-web';

// SERVE_WEB=on: one address serves the API, the admin panel and the guardian page.
let app: INestApplication;
let root: string;

beforeAll(async () => {
  root = mkdtempSync(join(tmpdir(), 'serve-web-'));
  const admin = join(root, 'admin');
  const guardian = join(root, 'guardian');
  const commandCentre = join(root, 'cc');
  const landing = join(root, 'landing');
  mkdirSync(landing, { recursive: true });
  writeFileSync(join(landing, 'index.html'), '<title>landing</title>');
  writeFileSync(join(landing, 'privacy.html'), '<title>privacy</title>');
  writeFileSync(join(landing, 'terms.html'), '<title>terms</title>');
  writeFileSync(join(landing, 'styles.css'), 'body{}');
  mkdirSync(join(admin, 'assets'), { recursive: true });
  mkdirSync(join(guardian, 'assets'), { recursive: true });
  mkdirSync(join(commandCentre, 'assets'), { recursive: true });
  writeFileSync(join(admin, 'index.html'), '<title>admin</title>');
  writeFileSync(join(admin, 'assets', 'app-abc123.js'), 'console.log("admin")');
  writeFileSync(join(guardian, 'index.html'), '<title>guardian</title>');
  writeFileSync(join(guardian, 'assets', 'page-def456.js'), 'console.log("guardian")');
  writeFileSync(join(commandCentre, 'index.html'), '<title>command centre</title>');
  writeFileSync(join(commandCentre, 'assets', 'cc-789xyz.js'), 'console.log("cc")');
  writeFileSync(join(root, 'secret.txt'), 'outside');

  const env = validateEnv(process.env);
  app = (
    await Test.createTestingModule({ imports: [AppModule] }).compile()
  ).createNestApplication();
  configureApp(app, env);
  serveWeb(app, { admin, guardian, commandCentre, landing });
  await app.init();
});

afterAll(async () => {
  await app?.close();
  rmSync(root, { recursive: true, force: true });
});

const get = (path: string) => request(app.getHttpServer() as App).get(path);

it('serves the admin panel for its pages, and its built files', async () => {
  for (const path of ['/login', '/users', '/users/6f1c2a3b', '/live']) {
    const res = await get(path).expect(200);
    expect(res.text).toBe('<title>admin</title>');
    expect(res.headers['cache-control']).toBe('no-cache');
  }
  const js = await get('/assets/app-abc123.js').expect(200);
  expect(js.text).toContain('admin');
  expect(js.headers['cache-control']).toContain('immutable');
});

it('shows the landing page at / for visitors, and the admin dashboard for a logged-in admin', async () => {
  const visitor = await get('/').expect(200);
  expect(visitor.text).toBe('<title>landing</title>');
  expect(visitor.headers['cache-control']).toBe('no-cache');
  expect(visitor.headers.vary).toContain('Cookie');
  const admin = await get('/').set('Cookie', '__Host-sr_admin=abc').expect(200);
  expect(admin.text).toBe('<title>admin</title>');
});

it('serves the privacy policy, terms and landing files', async () => {
  for (const path of ['/privacy', '/privacy/']) {
    expect((await get(path).expect(200)).text).toBe('<title>privacy</title>');
  }
  expect((await get('/terms').expect(200)).text).toBe('<title>terms</title>');
  expect((await get('/lp/styles.css').expect(200)).text).toBe('body{}');
  expect((await get('/lp/missing.css')).status).toBe(404);
  expect((await get('/lp/../secret.txt')).text).not.toContain('outside');
});

it('serves the guardian page for SMS links and its files under /gw/', async () => {
  for (const path of ['/i/AbC_12-x', '/l/AbC_12-x']) {
    expect((await get(path).expect(200)).text).toBe('<title>guardian</title>');
  }
  expect((await get('/gw/assets/page-def456.js').expect(200)).text).toContain('guardian');
});

it('serves the Command Centre website under /ccw/, and leaves /cc/ to the server', async () => {
  for (const path of ['/ccw', '/ccw/']) {
    expect((await get(path).expect(200)).text).toBe('<title>command centre</title>');
  }
  expect((await get('/ccw/assets/cc-789xyz.js').expect(200)).text).toContain('cc');
  // The Command Centre API answers from the server, never with a page.
  // (404 while the Command Centre switch is off, 401 when on and not signed in.)
  const res = await get('/cc/me');
  expect([401, 404]).toContain(res.status);
  expect(res.text).not.toContain('<title>');
});

it('leaves every server route to the server', async () => {
  expect((await get('/health').expect(200)).body).toHaveProperty('status');
  await get('/v1/me').expect(401);
  await get('/admin/auth/me').expect((r) => expect(r.text).not.toContain('<title>'));
  await get('/g/l/unknown-code').expect(410);
});

it('never serves files outside the built folders', async () => {
  for (const path of [
    '/../secret.txt',
    '/gw/../secret.txt',
    '/%2e%2e/secret.txt',
    '/gw/%2e%2e/%2e%2e/secret.txt',
  ]) {
    const res = await get(path);
    expect(res.text).not.toContain('outside');
  }
  expect((await get('/gw/missing.js')).status).toBe(404);
});
