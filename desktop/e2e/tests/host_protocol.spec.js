import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('a host built for another protocol revision is reported once and not retried', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.hostProtocol = 0;
  await app.install();
  await app.goto();
  await expect.poll(() => app.ticketRequests.length).toBeGreaterThan(0);
  const main = page.getByRole('main');
  await expect(main.getByRole('heading', { name: 'Device unavailable', exact: true })).toBeVisible();
  await expect(main.getByText(/Incompatible MoonBit 365 version on this host/)).toBeVisible();
  await expect(main.locator('section[aria-busy]')).toHaveAttribute('aria-busy', 'false');
  await expect(main.getByRole('button', { name: /^(Try again|Refresh)$/i })).toHaveCount(0);
  const tickets = app.ticketRequests.length;
  // A dropped connection would request a new ticket within its backoff.
  await page.waitForTimeout(2000);
  expect(app.ticketRequests.length).toBe(tickets);
  // The handshake decides before the page sends the host any request.
  expect(app.requests.map(request => request.method)).toEqual([]);
});
