import { test, expect } from './support/test.js';
import { CloudHarness, authOrigin, cloudOrigin, sessionA, settledResponse } from './support/cloud_harness.js';
import { openAccountSettings } from './support/settings.js';

test('browser creates Cloud on first send through the existing composer and unified account', async ({ page, context }) => {
  const cloud = new CloudHarness(page, { cached: false });
  cloud.device.hostSettings.providers.deepseek.has_api_key = false;
  await context.addCookies([{ name: 'session', value: 'fixture-account', url: authOrigin }]);
  await cloud.install();
  await page.goto(authOrigin + '/cloud');
  await cloud.row(sessionA).waitFor();
  await cloud.create();
  await expect(page.getByRole('menuitem', { name: 'Local', exact: true })).toHaveCount(0);
  expect(cloud.device.requests.some(request => request.method === 'fs.create_unnamed_workspace')).toBe(false);
  expect(cloud.requests.filter(request => request.method === 'POST' && request.path === '/v1/sessions')).toHaveLength(0);
  await page.locator('#task').fill('Calculate 1 + 1');
  await page.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(page.locator('#transcript').getByText('您好 🌙 — calculation complete.', { exact: true })).toHaveCount(1);
  await expect(page.locator('#task')).toHaveValue('');
  expect(cloud.exchangeCount).toBe(0);
  const send = cloud.requests.find(request => request.method === 'POST' && request.path.endsWith('/commands'));
  expect(JSON.parse(send.body)).toEqual({ command: { command: 'prompt', content: 'Calculate 1 + 1' } });
  expect(cloud.hostRequests.filter(request => request.method === 'cloud.key')).toEqual([]);
  expect(send.headers.cookie).toBeUndefined();
  expect(send.headers.authorization).toMatch(/^Bearer ts_fixture-/);
  expect(cloud.requests.filter(request => request.path.startsWith('/v1/auth/cloud/'))).toEqual([]);
  expect(cloud.hostRequests.filter(request => request.method === 'cloud.authorize')).toEqual([]);
  expect(await page.evaluate(() => localStorage.getItem('seekmoon.cloud.token.v1'))).toBeNull();
});

test('Cloud keeps renamed chats and refreshes PR status on a 304 retry', async ({ page }) => {
  const cloud = new CloudHarness(page);
  const pr = {
    url: 'https://github.com/moonbitlang/openseek/pull/42', number: 42, title: 'Attached PR',
    state: 'open', draft: false, base: 'main', additions: 12, deletions: 4, changed_files: 2,
  };
  cloud.device.githubPullRequestSummaries[pr.url] = pr;
  await cloud.install();
  const url = cloudOrigin + '/v1/sessions';
  let etag = 'W/"list-1"';
  let title = 'First title';
  await page.route(url, async route => {
    const request = route.request();
    if (request.method() !== 'GET') return route.fallback();
    if (cloud.listOffline) return route.abort('failed');
    const headers = {
      'Access-Control-Allow-Origin': authOrigin,
      'Access-Control-Expose-Headers': 'ETag',
      'Cache-Control': 'no-store',
      ETag: etag,
    };
    if (await request.headerValue('If-None-Match') === etag) {
      return route.fulfill({ status: 304, headers });
    }
    const session = { id: sessionA, title, updated_at: 1, generating: false, pull_requests: [pr.url] };
    return route.fulfill({ headers, json: { sessions: [session] } });
  });
  let now = Date.now();
  await page.clock.setFixedTime(now);
  await cloud.goto();
  await expect(cloud.row(sessionA)).toContainText(title);
  const row = cloud.rowContainer(sessionA);
  await expect(row.getByLabel('Open pull request', { exact: true })).toHaveCount(1);

  async function returnToTab() {
    now += 10_000;
    await page.clock.setFixedTime(now);
    for (const hidden of [true, false]) {
      await page.evaluate(hidden => {
        Object.defineProperty(document, 'hidden', { configurable: true, value: hidden });
        Object.defineProperty(document, 'visibilityState', { configurable: true, value: hidden ? 'hidden' : 'visible' });
        document.dispatchEvent(new Event('visibilitychange'));
      }, hidden);
    }
  }
  const listResponse = () => settledResponse(page, r => r.url() === url && r.request().method() === 'GET');
  title = 'Renamed elsewhere';
  etag = 'W/"list-2"';
  const changed = listResponse();
  await returnToTab();
  const refreshed = await changed;
  expect(refreshed.status()).toBe(200);
  expect(await refreshed.request().headerValue('If-None-Match')).toBe('W/"list-1"');
  await expect(cloud.row(sessionA)).toContainText(title);

  cloud.listOffline = true;
  await returnToTab();
  const retry = page.locator('aside').getByRole('button', { name: 'Retry', exact: true });
  await expect(retry).toBeVisible();
  // The attached URL is unchanged, but GitHub can report a different state.
  cloud.device.githubPullRequestSummaries[pr.url] = { ...pr, state: 'merged' };
  cloud.listOffline = false;
  const unchanged = listResponse();
  await retry.click();
  expect((await unchanged).status()).toBe(304);
  await expect(retry).toHaveCount(0);
  await expect(cloud.row(sessionA)).toContainText(title);
  await expect(row.getByLabel('Merged pull request', { exact: true })).toHaveCount(1);
});

test('Cloud list retry recovers after a network failure without resending or losing the draft', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.listOffline = true;
  await cloud.install();
  await page.goto(`${authOrigin}/console/index.html?device=device-a`);
  await page.getByRole('button', { name: 'Cloud', exact: true }).click();
  const sidebar = page.locator('aside');
  await expect(sidebar.getByText('Couldn’t load chats', { exact: true })).toBeVisible();
  await cloud.create();
  const draft = page.locator('#task');
  await draft.fill('Keep this draft while reconnecting');
  const draftURL = page.url();

  cloud.listOffline = false;
  let release;
  cloud.pauseList = new Promise(resolve => { release = resolve; });
  const reads = () => cloud.requests.filter(request =>
    request.method === 'GET' && request.path === '/v1/sessions');
  const previousReads = reads().length;
  const retry = sidebar.getByRole('button', { name: 'Retry', exact: true });
  await retry.focus();
  await retry.press('Enter');
  try {
    await expect(sidebar).toContainText('Loading chats…');
    await expect(retry).toBeDisabled();
    await expect.poll(() => reads().length).toBe(previousReads + 1);
  } finally {
    release();
  }
  await expect(cloud.row(sessionA)).toBeVisible();
  await expect(retry).toHaveCount(0);
  await expect(page).toHaveURL(draftURL);
  await expect(draft).toHaveValue('Keep this draft while reconnecting');
  expect(reads().at(-1).headers.authorization).toBe('Bearer ts_fixture-123');
  expect(cloud.exchangeCount).toBe(0);
  expect(cloud.requests.filter(request => request.side === 'cloud' && request.method === 'POST')).toEqual([]);
});

test('browser account sign-out clears Cloud and never signs out the computer', async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  await cloud.goto();
  await cloud.open();
  const section = await openAccountSettings(page);
  await section.getByRole('button', { name: 'Sign out', exact: true }).click();
  expect(await page.evaluate(() => localStorage.getItem('seekmoon.cloud.token.v1'))).toBeNull();
  await expect(cloud.row(sessionA)).toBeHidden();
  expect(cloud.requests.filter(request => request.path === '/v2/auth/logout')).toHaveLength(1);
  expect(cloud.hostRequests.filter(request => request.method === 'auth.disconnect')).toEqual([]);
});
