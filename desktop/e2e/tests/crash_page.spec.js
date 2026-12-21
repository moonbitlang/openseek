import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test.beforeEach(async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
});

test('browser diagnostics do not replace the application', async ({ page }) => {
  const warnings = [];
  page.on('console', message => {
    if (message.type() === 'warning') warnings.push(message.text());
  });
  await page.evaluate(() => window.dispatchEvent(new ErrorEvent('error', {
    message: 'ResizeObserver loop completed with undelivered notifications.',
  })));
  await expect(page.locator('#frontend-crash')).toHaveCount(0);
  expect(warnings).toContain('ResizeObserver loop completed with undelivered notifications.');
});

// Formatting branches run in crash_page's JS unit test; keep the browser
// event wiring and literal-text rendering covered here.
test('unhandled rejection shows a crash page without interpreting HTML', async ({ page }) => {
  await page.evaluate(() => window.dispatchEvent(new PromiseRejectionEvent('unhandledrejection', {
    promise: Promise.resolve(), reason: 'rejected <tag>',
  })));
  await expect(page.locator('#frontend-crash').getByRole('heading')).toBeVisible();
  await expect(page.locator('#frontend-crash-reload')).toBeEnabled();
  const detail = page.locator('#frontend-crash-detail');
  await expect(detail).toHaveText('rejected <tag>');
  await expect(detail.locator('tag')).toHaveCount(0);
});
