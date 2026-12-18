import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('a host built for another protocol revision is reported once and not retried', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.hostProtocol = 0;
  await page.clock.install();
  await app.install();
  await app.goto();
  await expect.poll(() => app.ticketRequests.length).toBeGreaterThan(0);
  const main = page.getByRole('main');
  await expect(main.getByRole('heading', { level: 2 })).toBeVisible();
  await expect(main.getByText(/Incompatible MoonBit 365 version on this host/)).toBeVisible();
  await expect(main.locator('section[aria-busy]')).toHaveAttribute('aria-busy', 'false');
  await expect(main.locator('section button:not([data-console-action="sign-out"])')).toHaveCount(0);
  // Advance past the normal reconnect backoff without waiting in real time.
  await page.clock.runFor(2000);
  await expect(main.locator('section[aria-busy]')).toHaveAttribute('aria-busy', 'false');
  expect(app.ticketRequests).toHaveLength(1);
  // The handshake decides before the page sends the host any request.
  expect(app.requests.map(request => request.method)).toEqual([]);
});
