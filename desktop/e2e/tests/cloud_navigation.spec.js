import { test, expect } from './support/test.js';
import { openAccountMenu } from './support/account_menu.js';
import { CloudHarness, authOrigin, domesticGuest, guest, sessionA, sessionC } from './support/cloud_harness.js';

const cloudLogin = page => page.locator('main [data-console-action="sign-in"]');
const sessionURL = id => `${authOrigin}/cloud/session/${id}`;
const creations = cloud => cloud.requests.filter(r => r.side === 'cloud' && r.path === '/v1/sessions' && r.method === 'POST');

test('Cloud session direct access and refresh do not depend on catalog membership or a device', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.sessionIds = [];
  cloud.histories.set(sessionA, { messages: [{ id: 1, task_id: 'old-task', kind: 'assistant_message', data: { content: 'Deep linked history' }, created_at: 1000 }], generating: false, outcome: null });
  // The page connects the account's online devices for the Work list; Cloud
  // must work with none of them reachable.
  cloud.device.connectionAvailable = false;
  await cloud.install();
  await page.goto(sessionURL(sessionA));
  await expect(page.locator('#transcript')).toContainText('Deep linked history');
  await expect(page.locator('#task')).toBeEditable();
  cloud.sessionIds = [sessionA];
  await page.reload();
  await expect(page.locator('#task')).toBeEnabled();
  await page.locator('#task').fill('Temporary draft');
  await page.reload();
  await expect(page.locator('#transcript')).toContainText('Deep linked history');
  await expect(page.locator('#task')).toHaveValue('');
  expect(creations(cloud)).toEqual([]);
  expect(cloud.device.socket).toBeNull();
});

test('Cloud login returns to the exact deep link without creating a session', async ({ page }) => {
  const cloud = new CloudHarness(page, { cached: false });
  await cloud.install();
  const destination = `${sessionURL(sessionA)}?source=shared`;
  await page.goto(destination);
  const login = cloudLogin(page);
  await expect(login).toBeVisible();
  const request = page.waitForRequest(request => new URL(request.url()).pathname === '/v2/auth/login');
  await login.click();
  expect(new URL((await request).url()).searchParams.get('return_to')).toBe(`/cloud/session/${sessionA}?source=shared`);
  await expect(page).toHaveURL(destination);
  await expect(page.locator('#task')).toBeVisible();
  expect(creations(cloud)).toEqual([]);
});

const storedGuest = { ...guest, is_guest: true };

test('Domestic guests claim on first send, resume Cloud and sign in without transferring the session', async ({ page }) => {
  const { cloud, claims } = await domesticGuest(page);
  await page.addInitScript(() => localStorage.setItem('openseek.language', 'en'));
  await page.goto('https://moonbit365.cn/cloud');
  await page.context().addCookies([{ name: 'fixture', value: 'unrelated', url: cloud.authOrigin }]);
  await page.locator('[id="section:openseek.projects:group:primary"]').click();
  const task = page.locator('#task');
  await expect(task).toBeEditable();
  await expect(page.locator('#composer-attach')).toBeVisible();
  await task.fill('   ');
  await task.press('Enter');
  await task.fill('Write a short example');
  expect(claims).toHaveLength(0);
  expect(cloud.requests.filter(r => r.side === 'cloud')).toEqual([]);
  await task.press('Enter');
  const prompts = () => cloud.requests.filter(r => r.path.endsWith('/commands'));
  await expect(page.locator('#transcript')).toContainText('calculation complete');
  expect(prompts()).toHaveLength(1);
  expect(claims).toHaveLength(1);
  expect(claims[0].method).toBe('POST');
  expect(claims[0].headers.authorization).toBeUndefined();
  expect(claims[0].headers.cookie).toBeUndefined();
  const installation = claims[0].headers['x-guest-installation'];
  expect(installation).toMatch(/^[a-z0-9-]{16,128}$/);
  expect(creations(cloud)).toHaveLength(1);
  expect(prompts()[0].body).toContain('Write a short example');
  expect(await page.evaluate(() => JSON.parse(localStorage.getItem('seekmoon.account.v1')))).toEqual(storedGuest);
  await expect(page).toHaveURL('https://moonbit365.cn/cloud/session/' + sessionC);
  await page.reload();
  await expect(page.locator('#transcript')).toContainText('calculation complete');
  await expect(task).toBeEditable();
  await expect(page.locator('#composer-attach')).toBeVisible();
  for (const headers of cloud.requests.filter(r => r.side === 'cloud').map(r => r.headers)) {
    expect(headers.authorization).toBe('Bearer ' + guest.token);
  }
  expect(claims).toHaveLength(1);
  expect(prompts()).toHaveLength(1);
  cloud.sessionIds = [sessionA];
  const cut = cloud.requests.length;
  await expect(page.locator('.cloud-sign-in')).toHaveCount(0);
  await openAccountMenu(page);
  await page.locator('#sidebar-menu-account').click();
  await expect(page).toHaveURL('https://moonbit365.cn/cloud');
  await expect(task).toBeEditable();
  await expect(page.locator('#transcript')).not.toContainText('calculation complete');
  await expect.poll(() => cloud.requests.slice(cut).some(r => r.path === '/v1/sessions' &&
    r.headers.authorization === 'Bearer ' + cloud.account().token)).toBe(true);
  expect(await page.evaluate(() => JSON.parse(localStorage.getItem('seekmoon.account.v1')))).toEqual(cloud.account());
  await expect(page.locator('#composer-attach')).toBeVisible();
  expect(await page.evaluate(() => localStorage.getItem('seekmoon.guest.installation.v1'))).toBe(installation);
  expect(claims).toHaveLength(1);
  expect(creations(cloud)).toHaveLength(1);
});
