import { test, expect, sidebarMode } from './support/test.js';
import { CloudHarness } from './support/cloud_harness.js';
import { openAccountSettings } from './support/settings.js';

test('a project draft survives Chat navigation and account sign-out', async ({ page }) => {
  const cloud = new CloudHarness(page, { desktop: true });
  await cloud.install();
  await cloud.goto();
  await sidebarMode(page, 'Desktop').click();
  await cloud.device.openSession();
  await page.locator('#task').fill('Keep this project draft');
  await sidebarMode(page, 'Cloud').click();
  await cloud.open();
  const account = await openAccountSettings(page);
  await account.getByRole('button', { name: 'Sign out', exact: true }).click();
  await page.getByRole('dialog', { name: 'Settings', exact: true })
    .getByRole('button', { name: 'Dismiss', exact: true }).click();
  await sidebarMode(page, 'Desktop').click();
  await cloud.device.openSession();
  await expect(page.locator('#task')).toHaveValue('Keep this project draft');
  await page.locator('#send').click();
  await expect.poll(() => cloud.hostRequests.find(request => request.method === 'agent.start')?.params.task).toBe('Keep this project draft');
  await expect(page.locator('#task')).toHaveValue('');
  await expect(page.getByText('Keep this project draft', { exact: true })).toBeVisible();
  expect(cloud.requests.some(request => request.method === 'POST' && request.path.endsWith('/commands'))).toBe(false);
});
