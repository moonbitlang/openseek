import { test, expect } from './support/test.js';
import { openAccountSettings } from './support/settings.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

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
  const account = await openAccountSettings(page);
  const signOut = account.getByRole('button', { name: 'Sign out', exact: true });
  await signOut.click();
  await expect(page.getByText('Retry \uFFFD', { exact: true })).toBeVisible();
  await expect(signOut).toBeEnabled();
  failLogout = false;
  await signOut.click();
  await expect(page.locator('main a[href^="/v2/auth/login"]')).toBeVisible();
  expect(logout.method).toBe('POST');
  expect(logout.body?.length ?? 0).toBe(0);
  expect(logout.headers.cookie).toContain('session=fixture');
});
