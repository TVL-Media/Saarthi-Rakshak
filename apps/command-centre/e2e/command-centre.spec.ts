import { expect, test, type Page } from '@playwright/test';
import type { CaseDetails, CaseRow, Me, QueueData } from '../src/api';

// The server's replies are faked per test; nothing here is stored anywhere.
const json = (page: Page, method: string, path: string, status: number, body?: unknown) =>
  page.route(`**${path}`, (route) =>
    route.request().method() === method
      ? route.fulfill({
          status,
          contentType: 'application/json',
          body: body === undefined ? '' : JSON.stringify(body),
        })
      : route.fallback(),
  );

const me = (over: Partial<Me> = {}): Me => ({
  id: 'op-1',
  loginId: 'noida.op1',
  name: 'Asha Verma',
  role: 'operator',
  region: 'noida',
  mustChangePassword: false,
  ...over,
});

const row = (over: Partial<CaseRow> = {}): CaseRow => ({
  id: '11111111-2222-3333-4444-555555555555',
  caseNo: 7,
  isTest: false,
  trigger: 'button',
  sosStatus: 'active',
  startedAt: new Date(Date.now() - 3 * 60_000).toISOString(),
  elapsedSeconds: 180,
  phone: '+91 98•• ••0001',
  lastLocationAt: new Date(Date.now() - 20_000).toISOString(),
  locationStale: false,
  guardians: { accepted: 2, responding: 0 },
  owner: null,
  firstActionAt: null,
  priority: 'critical',
  alerts: ['no_guardian_response'],
  closed: null,
  ...over,
});

const queue = (rows: CaseRow[]): QueueData => ({
  generatedAt: new Date().toISOString(),
  counts: {
    activeSos: rows.length,
    unclaimed: rows.length,
    critical: rows.length,
    awaitingClosure: 0,
    closedToday: 0,
  },
  rows,
});

const details = (r: CaseRow): CaseDetails => ({
  ...r,
  user: { name: 'Priya Sharma', phone: '+91 98•• ••0001' },
  endReason: null,
  location: {
    lat: 28.5678,
    lng: 77.3123,
    accuracyM: 12,
    at: new Date().toISOString(),
    battery: 41,
    network: '4G',
    trail: [],
  },
  guardianList: [
    {
      label: 'Guardian 1 (brother) +91 98•• ••0003',
      sms: 'delivered',
      push: 'sent',
      openedAt: null,
      respondingAt: null,
    },
  ],
  audio: { clips: 2 },
  notes: [],
  timeline: [{ at: r.startedAt, source: 'system', text: 'SOS started (button)' }],
});

async function signedIn(page: Page, who: Me, rows: CaseRow[]) {
  await json(page, 'GET', '/cc/me', 200, who);
  await page.route('**/cc/queue**', (route) => route.fulfill({ json: queue(rows) }));
  await json(page, 'GET', '/cc/map', 200, { generatedAt: new Date().toISOString(), pins: [] });
  for (const r of rows)
    await page.route(`**/cc/cases/${r.id}**`, (route) =>
      route.request().method() === 'GET' ? route.fulfill({ json: details(r) }) : route.fallback(),
    );
}

test('not signed in: the sign-in form; a wrong password shows one plain message', async ({
  page,
}) => {
  await json(page, 'GET', '/cc/me', 401, { message: 'Not logged in', reason: 'no_session' });
  await json(page, 'POST', '/cc/auth/login', 401, { message: 'Login failed.' });
  await page.goto('/');
  await expect(page.getByRole('heading', { name: 'Command Centre' })).toBeVisible();
  await page.getByLabel('Login ID').fill('noida.op1');
  await page.getByLabel('Password').fill('not-the-password');
  await page.getByRole('button', { name: 'Sign in' }).click();
  await expect(page.getByRole('alert')).toContainText('Login failed');
});

test('a login ID that is an email gets a plain explanation, not "could not reach"', async ({
  page,
}) => {
  await json(page, 'GET', '/cc/me', 401, { message: 'Not logged in', reason: 'no_session' });
  await json(page, 'POST', '/cc/auth/login', 400, { message: 'Bad request' });
  await page.goto('/');
  await page.getByLabel('Login ID').fill('someone@example.com');
  await page.getByLabel('Password').fill('whatever-it-is');
  await page.getByRole('button', { name: 'Sign in' }).click();
  await expect(page.getByRole('alert')).toContainText('not an email address');
});

test('dark by default; the top-right button switches to light and it is remembered', async ({
  page,
}) => {
  await signedIn(page, me(), []);
  await page.goto('/');
  const html = page.locator('html');
  await expect(html).toHaveAttribute('data-theme', 'dark');
  await page.getByRole('button', { name: 'Switch to light theme' }).click();
  await expect(html).toHaveAttribute('data-theme', 'light');
  await page.reload();
  await expect(html).toHaveAttribute('data-theme', 'light');
  await expect(page.getByRole('button', { name: 'Switch to dark theme' })).toBeVisible();
});

test('cases show running numbers (CC-0007) and the search finds them', async ({ page }) => {
  const a = row({ caseNo: 7 });
  const b = row({
    id: '99999999-2222-3333-4444-555555555555',
    caseNo: 12,
    priority: 'high',
    alerts: [],
  });
  await signedIn(page, me(), [a, b]);
  await page.goto('/');
  await expect(page.getByText('CC-0007')).toBeVisible();
  await expect(page.getByText('CC-0012')).toBeVisible();
  const search = page.getByLabel('Search cases');
  await search.fill('12');
  await expect(page.getByText('CC-0012')).toBeVisible();
  await expect(page.getByText('CC-0007')).toHaveCount(0);
  await search.fill('cc-0007');
  await expect(page.getByText('CC-0007')).toBeVisible();
  await search.fill('99999');
  await expect(page.getByText(/No case matches/)).toBeVisible();
  await search.fill('');
  await page.getByRole('row', { name: /CC-0007/ }).click();
  await expect(page.getByRole('complementary', { name: 'Case' })).toContainText('CC-0007');
});

test('the switch is off: the site says so instead of a blank page', async ({ page }) => {
  await json(page, 'GET', '/cc/me', 404, { message: 'Not available yet.' });
  await page.goto('/');
  await expect(page.getByRole('status')).toContainText('not switched on');
});

test('a temporary password must be replaced before anything else', async ({ page }) => {
  await json(page, 'GET', '/cc/me', 200, me({ mustChangePassword: true }));
  await page.goto('/');
  await expect(page.getByRole('heading', { name: 'Choose your own password' })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Save password' })).toBeDisabled();
});

test('nothing happening: an empty queue says so (no invented cases)', async ({ page }) => {
  await signedIn(page, me(), []);
  await page.goto('/');
  await expect(page.getByText('No open cases')).toBeVisible();
  await expect(page.getByText('Map is not set up')).toBeVisible();
});

test('an operator opens a case, sees masked phone and location, and takes it', async ({ page }) => {
  const r = row();
  await signedIn(page, me(), [r]);
  let claimed = false;
  await page.route(`**/cc/cases/${r.id}/claim`, (route) => {
    claimed = true;
    return route.fulfill({ status: 204 });
  });
  await page.goto('/');
  await page.getByRole('row', { name: /Critical/ }).click();
  const panel = page.getByRole('complementary', { name: 'Case' });
  await expect(panel).toContainText('Priya Sharma');
  await expect(panel).toContainText('+91 98•• ••0001');
  await expect(panel).toContainText('28.56780, 77.31230');
  await expect(panel).toContainText('cannot be played or downloaded');
  await expect(page.locator('body')).not.toContainText('+919800000001');
  await panel.getByRole('button', { name: 'Take this case' }).click();
  expect(claimed).toBe(true);
});

test('a case cannot be closed while its SOS is still running', async ({ page }) => {
  await signedIn(page, me(), [row()]);
  await page.goto('/');
  await page.getByRole('row', { name: /Critical/ }).click();
  const panel = page.getByRole('complementary', { name: 'Case' });
  await expect(panel.getByRole('button', { name: 'Close case…' })).toBeDisabled();
  await expect(panel).toContainText('still running');
});

test('closing needs a summary; nothing is sent until there is one', async ({ page }) => {
  const r = row({ sosStatus: 'ended', priority: 'critical', alerts: ['awaiting_closure'] });
  await signedIn(page, me(), [r]);
  await page.goto('/');
  await page.getByRole('row', { name: /Critical/ }).click();
  const panel = page.getByRole('complementary', { name: 'Case' });
  await panel.getByRole('button', { name: 'Close case…' }).click();
  const submit = panel.getByRole('button', { name: 'Close case', exact: true });
  await expect(submit).toBeDisabled();
  await panel.getByLabel('Closing summary (required)').fill('Guardian reached her; safe.');
  await expect(submit).toBeEnabled();
  await expect(panel).toContainText('never changed');
});

test('an auditor can look but has no action buttons', async ({ page }) => {
  const r = row();
  await signedIn(page, me({ role: 'auditor', name: 'Ravi Auditor' }), [r]);
  await page.goto('/');
  await page.getByRole('row', { name: /Critical/ }).click();
  const panel = page.getByRole('complementary', { name: 'Case' });
  await expect(panel).toContainText('Priya Sharma');
  await expect(panel.getByRole('button', { name: 'Take this case' })).toHaveCount(0);
  await expect(page.getByRole('button', { name: 'My shift' })).toHaveCount(0);
  await expect(page.getByRole('button', { name: 'Reports' })).toBeVisible();
});

test('the session ending sends the person back to sign in with a reason', async ({ page }) => {
  await json(page, 'GET', '/cc/me', 200, me());
  await page.route('**/cc/queue**', (route) =>
    route.fulfill({ status: 401, json: { message: 'ended', reason: 'idle' } }),
  );
  await json(page, 'GET', '/cc/map', 200, { generatedAt: new Date().toISOString(), pins: [] });
  await page.goto('/');
  await expect(page.getByRole('status')).toContainText('30 minutes');
});
