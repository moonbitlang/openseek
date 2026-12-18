import { test, expect } from './support/test.js';
import { accountMenuTrigger, selectAccountMenuItem } from './support/account_menu.js';
import { LocalConsoleHarness, browserAccount } from './support/local_console_harness.js';
import { sessionA } from './support/cloud_harness.js';

async function openLocalWork(page, local) {
  await local.device.openSession();
  await expect(page.locator('#task')).toBeEnabled();
}

async function switchToCloudHome(page) {
  await page.locator('aside').getByRole('button', { name: 'New', exact: true }).click();
  await page.locator('#session-tray-env-trigger').click();
  await page.locator('.session-tray-popover').getByRole('button', { name: /^Cloud/ }).click();
}

const storedAccount = page => page.evaluate(() => JSON.parse(localStorage.getItem('seekmoon.account.v1')));

test('local Console signs in independently, keeps its account across reload, and logs out without losing local work', async ({ page, baseURL }) => {
  const local = new LocalConsoleHarness(page, baseURL);
  await local.install();
  await local.goto();
  await expect(page.locator('.cloud-home').getByRole('button', { name: 'Sign in', exact: true })).toBeVisible();
  await openLocalWork(page, local);
  await switchToCloudHome(page);
  await expect(page.locator('.cloud-home').getByRole('button', { name: 'Sign in', exact: true })).toBeVisible();
  await selectAccountMenuItem(page, 'Sign in');
  await expect(local.row(sessionA)).toBeVisible();
  expect(local.localRequests.some(request => request.path === '/v2/auth/login')).toBe(true);
  expect(await storedAccount(page)).toEqual(browserAccount);
  await page.reload();
  await expect(local.row(sessionA)).toBeVisible();
  await expect.poll(() => local.localSockets.length).toBeGreaterThan(0);
  local.device.socket.send(JSON.stringify({ jsonrpc: '2.0', method: 'auth.changed', params: {
    connected: true, user: { login: 'different-desktop-user', avatar_url: '' },
  } }));
  await local.open();
  await page.locator('#task').fill('Cloud with my independent browser account');
  await page.getByRole('button', { name: 'Send', exact: true }).click();
  await expect.poll(() => local.postCount).toBe(1);
  const requests = local.requests.filter(request => request.side === 'cloud');
  expect(requests.every(request => request.headers.authorization === `Bearer ${browserAccount.token}`)).toBe(true);
  await expect(page.locator('#transcript')).toContainText('您好 🌙 — calculation complete.');
  expect(await storedAccount(page)).toEqual(browserAccount);
  expect(local.localRequests.filter(request => request.path.startsWith('/v1/')).every(request => !request.headers.authorization)).toBe(true);
  expect(local.localSockets.every(url => new URL(url).search === '')).toBe(true);
  expect(local.device.ticketRequests).toEqual([]);

  // Logout clears only Cloud account state and preserves local work.
  await openLocalWork(page, local);
  await page.locator('#task').fill('Keep this local draft');
  const sockets = local.localSockets.length;
  await selectAccountMenuItem(page, 'Account');
  local.logoutStatus = 503;
  await page.getByRole('button', { name: 'Sign out', exact: true }).click();
  await expect(page.getByText('the relay answered HTTP 503', { exact: true })).toBeVisible();
  expect(await storedAccount(page)).toEqual(browserAccount);
  local.logoutStatus = 204;
  await page.getByRole('button', { name: 'Sign out', exact: true }).click();
  await page.keyboard.press('Escape');
  await expect(accountMenuTrigger(page)).toHaveAccessibleName('Account');
  expect(await storedAccount(page)).toBeNull();
  await expect(page.locator('#task')).toHaveValue('Keep this local draft');
  expect(local.localSockets).toHaveLength(sockets);
  expect(local.localRequests.filter(request => request.path === '/v2/auth/logout').every(request =>
    request.headers.authorization === `Bearer ${browserAccount.token}`)).toBe(true);
  await switchToCloudHome(page);
  await expect(local.row(sessionA)).toHaveCount(0);
  await expect(accountMenuTrigger(page)).toHaveAccessibleName('Account');
  await expect(page.locator('.cloud-home').getByRole('button', { name: 'Sign in', exact: true })).toBeVisible();
});
