import { test, expect } from './support/test.js';
import { selectAccountMenuItem } from './support/account_menu.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('auth/me network and HTTP 500 failures remain retryable', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  let mode = 'abort';
  let attempts = 0;
  await page.route('**/v2/auth/me', route => {
    attempts++;
    if (mode === 'abort') return route.abort('failed');
    if (mode === '500') return route.fulfill({ status: 500, body: 'unavailable' });
    return route.fallback();
  });
  await page.goto('/index.html?device=device-a');
  const gate = page.getByRole('main');
  await expect(gate.getByText(/the relay is unreachable:/)).toBeVisible();
  const retry = gate.getByRole('button', { name: 'Try again', exact: true });
  await expect(retry).toBeVisible();
  mode = '500';
  await retry.click();
  await expect(gate.getByText(/500/)).toBeVisible();
  await expect(retry).toBeVisible();
  const failedAttempts = attempts;
  mode = 'ok';
  await retry.click();
  await expect.poll(() => attempts).toBeGreaterThan(failedAttempts);
  await app.openSession();
  await expect(page.getByText('Browser result', { exact: true })).toBeVisible();
  await expect(retry).toBeHidden();
});

test('same-origin cookies, logout failure decoding, and empty logout POST survive HTTP transport replacement', async ({ page, context, baseURL }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await context.addCookies([{ name: 'session', value: 'fixture', url: baseURL }]);
  const meRequest = page.waitForRequest('**/v2/auth/me');
  await page.goto('/index.html?device=device-a');
  await app.openSession();
  expect((await (await meRequest).allHeaders()).cookie).toContain('session=fixture');
  let failLogout = true;
  let logout;
  await page.route('**/v2/auth/logout', async route => {
    if (failLogout) {
      return route.fulfill({
        status: 503, contentType: 'application/json',
        body: Buffer.concat([
          Buffer.from('\uFEFF{"error":"Retry '), Buffer.from([0xff]), Buffer.from('"}'),
        ]),
      });
    }
    logout = {
      method: route.request().method(),
      body: route.request().postDataBuffer(),
      headers: await route.request().allHeaders(),
    };
    await route.fulfill({ status: 204 });
  });
  await selectAccountMenuItem(page, 'Account');
  const signOut = page.getByRole('button', { name: 'Sign out', exact: true });
  await signOut.click();
  await expect(page.getByText('Retry \uFFFD', { exact: true })).toBeVisible();
  await expect(signOut).toBeEnabled();
  failLogout = false;
  await signOut.click();
  await expect(page.getByRole('link', { name: 'Sign in', exact: true })).toBeVisible();
  expect(logout.method).toBe('POST');
  expect(logout.body?.length ?? 0).toBe(0);
  expect(logout.headers.cookie).toContain('session=fixture');
});
