import { historyCacheRows } from './support/cloud_history_cache.js';
import { openAccountSettings } from './support/settings.js';
import { test, expect } from './support/test.js';
import { openAccountMenu, selectAccountMenuItem } from './support/account_menu.js';
import { CloudHarness, authOrigin, domesticGuest, guest, sessionA, sessionC } from './support/cloud_harness.js';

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
  const login = page.locator('.cloud-home').getByRole('button', { name: 'Sign in', exact: true });
  await expect(login).toBeVisible();
  const request = page.waitForRequest(request => new URL(request.url()).pathname === '/v2/auth/login');
  await login.click();
  expect(new URL((await request).url()).searchParams.get('return_to')).toBe(`/cloud/session/${sessionA}?source=shared`);
  await expect(page).toHaveURL(destination);
  await expect(page.locator('#task')).toBeVisible();
  expect(creations(cloud)).toEqual([]);
});

test('Overseas Cloud keeps the login gate and omits the domestic filing links', async ({ page }) => {
  const cloud = new CloudHarness(page, { cached: false });
  await cloud.install();
  await page.goto(`${authOrigin}/cloud`);
  await expect(page.locator('.cloud-home')).toBeVisible();
  await expect(page.getByRole('link', { name: '粤ICP备2026176002号' })).toHaveCount(0);
  await expect(page.getByRole('link', { name: 'support@moonbitlang.com' })).toHaveCount(0);

  await expect(page.locator('#task')).toHaveCount(0);
  expect(cloud.requests.some(r => r.path === '/v1/auth/guest')).toBe(false);
});

const storedGuest = { ...guest, is_guest: true };

test('Domestic Cloud shows the filing links with and without a signed-in account', async ({ page }) => {
  const { cloud, claims } = await domesticGuest(page);
  await page.goto('https://moonbit365.cn/cloud');
  await expect(page.locator('#task')).toBeEditable();
  expect(claims).toHaveLength(0);
  const icp = page.getByRole('link', { name: '粤ICP备2026176002号' });
  const support = page.getByRole('link', { name: 'support@moonbitlang.com' });
  await expect(icp).toBeVisible();
  await expect(icp).toHaveAttribute('href', 'https://beian.miit.gov.cn/');
  await expect(support).toBeVisible();
  await expect(support).toHaveAttribute('href', 'mailto:support@moonbitlang.com');

  cloud.accountSignedIn = true;
  await page.goto(`https://moonbit365.cn/cloud/session/${sessionA}`);
  await expect(page.locator('#task')).toBeVisible();
  await expect(icp).toBeVisible();
  await expect(icp).toHaveAttribute('href', 'https://beian.miit.gov.cn/');
  await expect(support).toBeVisible();
  await expect(support).toHaveAttribute('href', 'mailto:support@moonbitlang.com');
});

test('Domestic guests claim on first send, resume Cloud and sign in without transferring the session', async ({ page }) => {
  const { cloud, claims } = await domesticGuest(page);
  await page.addInitScript(() => localStorage.setItem('openseek.language', 'en'));
  await page.goto('https://moonbit365.cn/cloud');
  await page.context().addCookies([{ name: 'fixture', value: 'unrelated', url: cloud.authOrigin }]);
  await page.locator('aside').getByRole('button', { name: /^(新建|New)$/ }).click();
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
  await selectAccountMenuItem(page, 'Sign in');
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

test('A restored domestic guest can use Cloud skills without account schedules or device registration', async ({ page }) => {
  const { cloud, claims } = await domesticGuest(page);
  const relayRequests = [];
  page.on('request', request => {
    const { pathname } = new URL(request.url());
    if (pathname === '/v2/devices' || pathname.startsWith('/v2/push/')) relayRequests.push(pathname);
  });
  await page.addInitScript(session => {
    localStorage.setItem('openseek.language', 'en');
    localStorage.setItem('seekmoon.account.v1', JSON.stringify(session));
  }, storedGuest);
  await page.goto(cloud.authOrigin + '/cloud');
  await expect(page.locator('#task')).toBeEditable();
  await page.locator('#session-tray-project-trigger').click();
  await expect(page.getByText(/^(从 GitHub 仓库导入|From GitHub)$/)).toHaveCount(0);
  await page.keyboard.press('Escape');
  await expect.poll(() => cloud.requests.find(r => r.path === '/v1/me/skills')?.headers.authorization).toBe('Bearer ' + guest.token);
  const menu = await openAccountMenu(page);
  await expect(menu).toBeVisible();
  await expect(menu.getByRole('menuitem', { name: 'Scheduled', exact: true })).toHaveCount(0);
  await page.keyboard.press('Escape');
  const accountSettings = await openAccountSettings(page);
  await expect(accountSettings.getByRole('button', { name: 'Sign in', exact: true })).toBeVisible();
  await expect(accountSettings.getByRole('button', { name: 'Sign out', exact: true })).toHaveCount(0);
  await expect(accountSettings.getByRole('button', { name: 'Delete account', exact: true })).toHaveCount(0);
  expect(cloud.requests.filter(r => ['/v1/me/preferences', '/v1/me/github/repos', '/v1/me/connectors/list', '/v1/schedules'].includes(r.path))).toEqual([]);
  expect(relayRequests).toEqual([]);
  expect(claims).toHaveLength(0);
});

test('A declined guest claim offers login without retrying or creating a session', async ({ page }) => {
  const { claims, cloud } = await domesticGuest(page, { claimStatus: 429 });
  await page.goto('https://moonbit365.cn/cloud');
  await page.locator('#task').fill('hello');
  await page.locator('#task').press('Enter');
  await expect(page.locator('.cloud-home').getByRole('button', { name: /^(登录|Sign in)$/ })).toBeVisible();
  expect(claims).toHaveLength(1);
  expect(creations(cloud)).toHaveLength(0);
});

test('An expired guest returns to login without a new claim', async ({ page }) => {
  const { claims, cloud } = await domesticGuest(page);
  cloud.listStatus = 401;
  await page.addInitScript(session => {
    if (location.pathname.endsWith(session.id)) localStorage.setItem('seekmoon.account.v1', JSON.stringify(session.guest));
  }, { id: sessionC, guest: storedGuest });
  await page.goto(cloud.authOrigin + '/cloud/session/' + sessionC);
  const login = page.locator('.cloud-home').getByRole('button', { name: /^(登录|Sign in)$/ });
  await expect(login).toBeVisible();
  expect(await page.evaluate(() => localStorage.getItem('seekmoon.account.v1'))).toBeNull();
  const cut = cloud.requests.length;
  await login.click();
  await expect(page).toHaveURL(cloud.authOrigin + '/cloud');
  await expect(page.locator('#task')).toBeEditable();
  expect(cloud.requests.slice(cut).some(r => r.path.includes(sessionC))).toBe(false);
  expect(claims).toHaveLength(0);
  expect(creations(cloud)).toHaveLength(0);
});

test('First send preserves input when Cloud creation fails and retries without a second claim', async ({ page }) => {
  const { claims, cloud } = await domesticGuest(page);
  cloud.createStatus = 503;
  await page.goto(cloud.authOrigin + '/cloud');
  const task = page.locator('#task');
  await task.fill('Keep this draft');
  await task.press('Enter');
  await expect(page.locator('main')).toContainText('503');
  await expect(task).toHaveValue('Keep this draft');
  cloud.createStatus = 201;
  await task.press('Enter');
  await expect(page.locator('#transcript')).toContainText('calculation complete');
  expect(claims).toHaveLength(1);
  expect(cloud.requests.filter(r => r.path.endsWith('/commands'))).toHaveLength(1);
});

test('Another tab signing in during the first send leaves this tab on the guest until reload', async ({ page, context }) => {
  const { cloud } = await domesticGuest(page);
  const other = await context.newPage();
  const { cloud: signedIn } = await domesticGuest(other);
  let release;
  const held = new Promise(resolve => { release = resolve; });
  await page.route(cloud.authOrigin + '/v1/auth/guest', async route => {
    await held;
    await route.fulfill({ status: 201, json: guest }).catch(() => {});
  });
  await page.goto(cloud.authOrigin + '/cloud');
  const requested = page.waitForRequest(cloud.authOrigin + '/v1/auth/guest');
  await page.locator('#task').fill('Keep this in the guest conversation');
  await page.locator('#task').press('Enter');
  await requested;
  signedIn.accountSignedIn = true;
  cloud.accountSignedIn = true;
  await other.goto(signedIn.authOrigin + '/cloud');
  await expect(other.locator('#task')).toBeEditable();
  release();
  await expect(page.locator('#transcript')).toContainText('calculation complete');
  const sends = cloud.requests.filter(r => r.path.endsWith('/commands'));
  expect(sends).toHaveLength(1);
  expect(sends[0].headers.authorization).toBe('Bearer ' + guest.token);
  expect(sends[0].body).toContain('Keep this in the guest conversation');
  expect(cloud.requests.some(r => r.headers.authorization === 'Bearer ' + signedIn.account().token)).toBe(false);
  expect(await page.evaluate(() => JSON.parse(localStorage.getItem('seekmoon.account.v1')))).toEqual(signedIn.account());

  // The old page can still finish a guest list request until navigation commits.
  await page.reload({ waitUntil: 'commit' });
  const cut = cloud.requests.length;
  await expect.poll(() => cloud.requests.slice(cut).find(r => r.path === '/v1/sessions')?.headers.authorization)
    .toBe('Bearer ' + signedIn.account().token);
  expect(cloud.requests.slice(cut).some(r => r.path === '/v2/auth/me')).toBe(false);
  expect(cloud.requests.slice(cut).some(r => r.path.endsWith('/commands'))).toBe(false);
});

test('An open guest tab uses its own credential until reload reads the newly saved account', async ({ page, context }) => {
  const { cloud, claims } = await domesticGuest(page);
  await page.goto(cloud.authOrigin + '/cloud');
  await expect(page.locator('#task')).toBeEditable();
  await page.evaluate(session => localStorage.setItem('seekmoon.account.v1', JSON.stringify(session)), storedGuest);
  await page.reload();
  await expect(page.locator('#task')).toBeEditable();
  const other = await context.newPage();
  const { cloud: signedIn } = await domesticGuest(other);
  signedIn.accountSignedIn = true;
  await other.goto(signedIn.authOrigin + '/cloud');
  await expect.poll(() => page.evaluate(() => JSON.parse(localStorage.getItem('seekmoon.account.v1'))))
    .toEqual(signedIn.account());

  await page.locator('#task').fill('Still in my guest tab');
  await page.locator('#task').press('Enter');
  await expect(page.locator('#transcript')).toContainText('calculation complete');
  expect(cloud.requests.find(r => r.path.endsWith('/commands')).headers.authorization).toBe('Bearer ' + guest.token);
  expect(claims).toHaveLength(0);
  // The old page can still finish a guest list request until navigation commits.
  await page.reload({ waitUntil: 'commit' });
  const cut = cloud.requests.length;
  await expect.poll(() => cloud.requests.slice(cut).find(r => r.path === '/v1/sessions')?.headers.authorization)
    .toBe('Bearer ' + signedIn.account().token);
  expect(cloud.requests.slice(cut).some(r => r.path === '/v2/auth/me')).toBe(false);
});

test('Reloading a guest session with an active login cookie switches to the signed-in account at /cloud', async ({ page }) => {
  const { cloud, claims } = await domesticGuest(page);
  cloud.accountSignedIn = true;
  cloud.sessionIds = [sessionA];
  await page.addInitScript(session => {
    if (location.pathname.endsWith(session.id)) localStorage.setItem('seekmoon.account.v1', JSON.stringify(session.guest));
  }, { id: sessionC, guest: storedGuest });
  await page.goto(cloud.authOrigin + '/cloud/session/' + sessionC);
  await expect(page).toHaveURL(cloud.authOrigin + '/cloud');
  await expect(page.locator('#task')).toBeEditable();
  await expect.poll(() => cloud.requests.some(r => r.path === '/v1/sessions' &&
    r.headers.authorization === 'Bearer ' + cloud.account().token)).toBe(true);
  expect(cloud.requests.some(r => r.path.includes(sessionC))).toBe(false);
  expect(await page.evaluate(() => JSON.parse(localStorage.getItem('seekmoon.account.v1')))).toEqual(cloud.account());
  expect(claims).toHaveLength(0);
});

test('A cached signed-in account takes precedence over a different cookie', async ({ page }) => {
  const { cloud, claims } = await domesticGuest(page);
  const cached = cloud.account();
  cloud.userId = '456';
  cloud.accountSignedIn = true;
  await page.addInitScript(cached => {
    localStorage.setItem('seekmoon.account.v1', JSON.stringify(cached));
  }, cached);
  await page.goto(cloud.authOrigin + '/cloud');
  await expect.poll(() => cloud.requests.find(r => r.path === '/v1/sessions')?.headers.authorization)
    .toBe('Bearer ' + cached.token);
  expect(cloud.requests.some(r => r.path === '/v2/auth/me')).toBe(false);
  expect(claims).toHaveLength(0);
});

for (const deleting of [false, true]) {
  test('Domestic ' + (deleting ? 'account deletion' : 'sign-out') + ' clears history and restores the guest composer', async ({ page }) => {
    const { cloud, claims } = await domesticGuest(page);
    cloud.accountSignedIn = true;
    await page.addInitScript(() => localStorage.setItem('openseek.language', 'en'));
    await page.route(cloud.authOrigin + '/v2/auth/account', route => route.fulfill({ status: 202, json: {} }));
    await page.goto(cloud.authOrigin + '/cloud');
    await page.locator('#task').fill('Private example');
    await page.locator('#task').press('Enter');
    await expect(page.locator('#transcript')).toContainText('calculation complete');
    const rows = async () => (await historyCacheRows(page)).filter(row => row.user === cloud.userId);
    await expect.poll(rows).toHaveLength(1);
    const account = await openAccountSettings(page);
    if (deleting) {
      await account.getByRole('button', { name: 'Delete account', exact: true }).click();
      await page.locator('#delete-account-dialog').getByRole('button', { name: 'Delete account', exact: true }).click();
    } else {
      await account.getByRole('button', { name: 'Sign out', exact: true }).click();
      await page.keyboard.press('Escape');
    }
    await expect.poll(rows).toHaveLength(0);
    await expect(page).toHaveURL(cloud.authOrigin + '/cloud');
    await expect(page.locator('#task')).toBeEditable();
    await expect(page.locator('#transcript')).not.toContainText('calculation complete');
    expect(claims).toHaveLength(0);
  });
}
