import { readFile } from 'node:fs/promises';
import { test, expect } from './support/test.js';
import { CloudHarness, authOrigin, sessionA } from './support/cloud_harness.js';

const bundle = new URL('../../dist/browser/', import.meta.url);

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
  await expect(page.locator('#task')).toBeDisabled();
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

test('Cloud views expose the MIIT ICP filing link only on moonbit365.cn', async ({ page }) => {
  const cloud = new CloudHarness(page, { cached: false });
  await cloud.install();
  await page.goto(`${authOrigin}/cloud`);
  await expect(page.locator('.cloud-home')).toBeVisible();
  await expect(page.getByRole('link', { name: '粤ICP备2026176002号' })).toHaveCount(0);
  await expect(page.getByRole('link', { name: 'support@moonbitlang.com' })).toHaveCount(0);

  let signedIn = false;
  await page.route('https://moonbit365.cn/**', async route => {
    const url = new URL(route.request().url());
    if (url.pathname === '/cloud' || url.pathname.startsWith('/cloud/')) {
      return route.fulfill({ contentType: 'text/html', body: await readFile(new URL('index.html', bundle), 'utf8') });
    }
    if (url.pathname.startsWith('/assets/')) {
      const path = url.pathname.slice(1);
      const contentType = path.endsWith('.js') || path.endsWith('.mjs') ? 'text/javascript' : path.endsWith('.css') ? 'text/css' : 'application/octet-stream';
      return route.fulfill({ contentType, body: await readFile(new URL(path, bundle)) });
    }
    if (url.pathname === '/desktop/releases/latest.json') {
      return route.fulfill({ status: 404, body: '' });
    }
    if (url.pathname === '/v2/auth/me' || url.pathname === '/v2/auth/session') {
      return signedIn
        ? route.fulfill({ status: 200, contentType: 'application/json', body: JSON.stringify(cloud.account()) })
        : route.fulfill({ status: 401, contentType: 'application/json', body: '{}' });
    }
    return route.fulfill({ status: 404, body: '' });
  });
  await page.route('https://cloud.moonbit365.cn/**', async route => {
    const headers = {
      'Access-Control-Allow-Origin': 'https://moonbit365.cn',
      'Access-Control-Allow-Headers': 'Authorization, Content-Type, If-None-Match',
      'Access-Control-Allow-Methods': 'GET, POST, PATCH, DELETE, OPTIONS',
    };
    if (route.request().method() === 'OPTIONS') return route.fulfill({ status: 204, headers });
    const path = new URL(route.request().url()).pathname;
    if (path === '/v1/sessions') {
      return route.fulfill({ status: 200, headers, contentType: 'application/json', body: JSON.stringify({ allow_shell: false, sessions: [{ id: sessionA, title: 'Domestic chat', pull_requests: [], updated_at: 1000, generating: false, archived: false, approval: 'ask', model: 'deepseek-flash', thinking: 'high' }] }) });
    }
    if (path === `/v1/sessions/${sessionA}/messages`) {
      return route.fulfill({ status: 200, headers, contentType: 'application/json', body: JSON.stringify({ messages: [], generating: false, outcome: null, session: { events: [] } }) });
    }
    if (path.endsWith('/events')) {
      return route.fulfill({ status: 200, headers, contentType: 'text/event-stream', body: `event: control_state\ndata: ${JSON.stringify(cloud.controlState(sessionA))}\n\n` });
    }
    return route.fulfill({ status: 200, headers, contentType: 'application/json', body: '{}' });
  });

  await page.goto('https://moonbit365.cn/cloud');
  await expect(page.locator('.cloud-home')).toBeVisible();
  const icp = page.getByRole('link', { name: '粤ICP备2026176002号' });
  const support = page.getByRole('link', { name: 'support@moonbitlang.com' });
  await expect(icp).toBeVisible();
  await expect(icp).toHaveAttribute('href', 'https://beian.miit.gov.cn/');
  await expect(support).toBeVisible();
  await expect(support).toHaveAttribute('href', 'mailto:support@moonbitlang.com');

  signedIn = true;
  await page.goto(`https://moonbit365.cn/cloud/session/${sessionA}`);
  await expect(page.locator('#task')).toBeVisible();
  await expect(icp).toBeVisible();
  await expect(icp).toHaveAttribute('href', 'https://beian.miit.gov.cn/');
  await expect(support).toBeVisible();
  await expect(support).toHaveAttribute('href', 'mailto:support@moonbitlang.com');
});

