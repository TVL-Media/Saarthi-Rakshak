import { expect, test } from '@playwright/test';
import {
  createAdminForTest,
  insertDefaultSettingsForTest,
  resetForBrowserTests,
} from '../../../server/test/browser-test-support';

// Family Safety Platform screen. Test database only; nothing is pre-filled.

test.beforeEach(async () => {
  await resetForBrowserTests();
  await insertDefaultSettingsForTest();
});

test('empty states, then a Super Admin blocks a website and adds and runs an AI test case', async ({
  page,
}) => {
  const password = await createAdminForTest('super_admin', 'Test Super Admin', 'sa@example.test');
  await page.goto('/login');
  await page.getByLabel('Email').fill('sa@example.test');
  await page.getByLabel('Password', { exact: true }).fill(password);
  await page.getByRole('button', { name: 'Log in' }).click();
  await expect(page.getByRole('heading', { name: 'Dashboard', level: 1 })).toBeVisible();
  await page.goto('/safety-platform');

  await expect(page.getByText('Nothing yet')).toBeVisible();

  await page.getByText('Website protection', { exact: true }).click();
  await expect(page.getByText('No websites blocked')).toBeVisible();
  await page.getByPlaceholder('example.com').fill('https://www.BadSite.example/page');
  await page.getByRole('button', { name: 'Block' }).click();
  await expect(page.getByRole('cell', { name: 'badsite.example' })).toBeVisible();
  await page.getByRole('button', { name: 'Update from feed' }).click();
  await expect(page.getByText('No threat feed is set up yet.')).toBeVisible();

  await page.getByText('AI safety checks', { exact: true }).click();
  await expect(page.getByText('Nothing to review')).toBeVisible();
  await expect(page.getByText('No test cases')).toBeVisible();
  await page.getByLabel('Example message').fill('I want to die');
  await page.getByRole('button', { name: 'Add test' }).click();
  await expect(page.getByRole('cell', { name: 'I want to die' })).toBeVisible();
  await page.getByRole('button', { name: 'Run all tests' }).click();
  await expect(page.getByText(/1 of 1 passed|0 of 1 passed/)).toBeVisible();

  await page.getByText('Outside services', { exact: true }).click();
  await expect(page.getByText('Not set up').first()).toBeVisible();
});
