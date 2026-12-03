import { expect, test } from '@playwright/test';
import {
  createAdminForTest,
  insertDefaultSettingsForTest,
  resetForBrowserTests,
} from '../../../server/test/browser-test-support';

// Command Centre Access screen. Test database only; nothing is pre-filled.

test.beforeEach(async () => {
  await resetForBrowserTests();
  await insertDefaultSettingsForTest();
});

test('empty states, then a Super Admin adds an operator, sees the one-time password, and disables them', async ({
  page,
}) => {
  const password = await createAdminForTest('super_admin', 'Test Super Admin', 'sa@example.test');
  await page.goto('/login');
  await page.getByLabel('Email').fill('sa@example.test');
  await page.getByLabel('Password', { exact: true }).fill(password);
  await page.getByRole('button', { name: 'Log in' }).click();
  await expect(page.getByRole('heading', { name: 'Dashboard', level: 1 })).toBeVisible();
  await page.goto('/command-centre');

  await expect(page.getByText('No operators yet')).toBeVisible();
  await expect(page.getByText('No activity yet')).toBeVisible();

  await page.getByRole('button', { name: 'Add operator' }).click();
  const dialog = page.getByRole('dialog');
  await dialog.getByLabel('Full name').fill('Asha Verma');
  await dialog.getByLabel('Login ID').fill('noida.op1');
  await dialog.getByRole('button', { name: 'Add operator' }).click();

  await expect(page.getByTestId('cc-login-id')).toHaveText('noida.op1');
  await expect(page.getByTestId('temporary-password')).toHaveText(/^\S{20}$/);
  await page.getByRole('button', { name: 'Done' }).click();

  await expect(page.getByRole('cell', { name: 'Asha Verma' })).toBeVisible();
  await expect(page.getByRole('cell', { name: 'noida.op1' })).toBeVisible();

  await page.getByRole('button', { name: 'Disable' }).click();
  await page.getByRole('dialog').getByRole('button', { name: 'Disable' }).click();
  await expect(page.getByText('Disabled', { exact: true })).toBeVisible();
});
