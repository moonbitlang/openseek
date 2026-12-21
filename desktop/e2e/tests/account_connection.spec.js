import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function seed(page) {
  await page.addInitScript(() => localStorage.setItem('seekmoon.account.v1', JSON.stringify({ token: 'ts_account-A', user: { user_id: 'A', login: 'alice', avatar_url: '' } })));
}

test('device sockets use the cached account ticket instead of another account cookie', async ({ page, context, baseURL }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await seed(page);
  await context.addCookies([{ name: 'session', value: 'cookie-for-B', url: baseURL }]);
  await page.goto('/index.html?device=device-a');
  await app.openSession();
  expect(app.ticketRequests).toHaveLength(1);
  expect(new URL(app.ticketRequests[0].url).pathname).toBe('/v2/devices/device-a/connect-ticket');
  expect(app.ticketRequests[0].headers.authorization).toBe('Bearer ts_account-A');
  expect(app.ticketRequests[0].headers.cookie).toContain('cookie-for-B');
  expect(new URL(app.socketURLs[0]).pathname).toBe('/v2/devices/device-a/ws');
  expect(app.socketURLs[0]).toContain('?ticket=wst_');
  expect(app.socketURLs[0]).not.toContain('ts_');
  const first = app.socketTickets[0];
  await app.socket.close({ code: 1001, reason: 'Fixture reconnect' });
  await expect.poll(() => app.socketTickets.length).toBe(2);
  expect(app.socketTickets[1]).not.toBe(first);
  expect(app.ticketRequests[1].headers.authorization).toBe('Bearer ts_account-A');
});
