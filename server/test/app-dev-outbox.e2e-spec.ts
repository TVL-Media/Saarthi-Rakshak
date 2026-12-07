import { JobQueue } from '../src/app/jobs/job-queue';
import { ManualJobQueue } from '../src/app/jobs/manual-job-queue';
import {
  appUser,
  bearer,
  http,
  resetAppTest,
  startAppTest,
  stopAppTest,
  type AppTestContext,
} from './app-test-support';

const KEY = 'outbox-test-key-1234567890';

describe('SMS outbox page (development only)', () => {
  let ctx: AppTestContext;

  afterEach(async () => {
    await stopAppTest(ctx);
    delete process.env.DEV_OUTBOX_KEY;
  });

  async function start(key: string | null = KEY) {
    if (key) process.env.DEV_OUTBOX_KEY = key;
    ctx = await startAppTest();
    await resetAppTest(ctx);
  }

  async function inviteGuardian() {
    const { token } = await appUser(ctx);
    await http(ctx).patch('/v1/me').set(bearer(token)).send({ name: 'Priya Sharma' });
    await http(ctx)
      .post('/v1/guardians')
      .set(bearer(token))
      .send({ name: 'Ravi <b>', phone: '98123 00001' })
      .expect(201);
    await ctx.app.get<JobQueue, ManualJobQueue>(JobQueue).run();
  }

  it('lists each SMS "sent" with a masked number and clickable links', async () => {
    await start();
    await http(ctx)
      .get(`/dev/outbox?key=${KEY}`)
      .expect(200)
      .expect('Content-Type', /text\/html/)
      .expect(/No messages yet/);

    await inviteGuardian();
    const res = await http(ctx).get(`/dev/outbox?key=${KEY}`).expect(200);
    const html = res.text;
    expect(html).toContain('+91 98•• ••0001');
    expect(html).not.toContain('9812300001');
    expect(html).toContain('Invite');
    expect(html).toMatch(/<a href="http[^"]+\/i\/[A-Za-z0-9_-]+"/);
    // The guardian's name is shown as text, never as HTML.
    expect(html).toContain('Ravi &lt;b&gt;');
    expect(html).not.toContain('Ravi <b>');
  });

  it('is not found without the right key', async () => {
    await start();
    await http(ctx).get('/dev/outbox').expect(404);
    await http(ctx).get('/dev/outbox?key=wrong-key-wrong-key-123').expect(404);
  });

  it('does not exist when DEV_OUTBOX_KEY is not set', async () => {
    await start(null);
    await inviteGuardian();
    await http(ctx).get(`/dev/outbox?key=${KEY}`).expect(404);
    expect(await ctx.redis.exists('dev:sms-outbox')).toBe(0);
  });
});
