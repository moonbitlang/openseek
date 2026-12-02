import { test, expect, sidebarMode } from './support/test.js';
import { CloudHarness } from './support/cloud_harness.js';

test('an empty Chat list starts a draft without creating a session', async ({ page }) => {
  const cloud = new CloudHarness(page, { desktop: true });
  cloud.sessionIds = [];
  await cloud.install();
  await page.goto('https://moonbit365.com/console/index.html?device=device-a');
  await sidebarMode(page, 'Chat').click();
  await expect.poll(() => cloud.requests.some(request => request.method === 'GET' && request.path === '/v1/sessions')).toBe(true);
  await cloud.create();
  await expect(page.getByRole('button', { name: 'Export conversation', exact: true })).toBeHidden();
  await expect(page.locator('#task')).toBeEnabled();
  await page.locator('#task').fill('An unsent chat draft');
  expect(cloud.requests.filter(request => request.method === 'POST' && request.path === '/v1/sessions')).toEqual([]);
});

test('a project draft survives Chat navigation and account sign-out', async ({ page }) => {
  const cloud = new CloudHarness(page, { desktop: true });
  await cloud.install();
  await cloud.goto();
  await sidebarMode(page, 'Work').click();
  await cloud.device.openSession();
  await page.locator('#task').fill('Keep this project draft');
  await sidebarMode(page, 'Chat').click();
  await cloud.open();
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await page.getByRole('tab', { name: 'Account', exact: true }).click();
  await page.getByRole('button', { name: 'Sign out', exact: true }).click();
  await page.getByRole('dialog', { name: 'Settings', exact: true })
    .getByRole('button', { name: 'Dismiss', exact: true }).click();
  await sidebarMode(page, 'Work').click();
  await cloud.device.openSession();
  await expect(page.locator('#task')).toHaveValue('Keep this project draft');
  await page.locator('#send').click();
  await expect.poll(() => cloud.hostRequests.find(request => request.method === 'agent.start')?.params.task).toBe('Keep this project draft');
  expect(cloud.requests.some(request => request.method === 'POST' && request.path.endsWith('/commands'))).toBe(false);
});
