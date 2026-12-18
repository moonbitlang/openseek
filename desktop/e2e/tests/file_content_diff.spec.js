import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('one file tab retains its identity across File, diff modes, and repeated opens', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await app.openSession();
  await app.openQuickOpen();
  await page.getByRole('option', { name: /main\.mbt/ }).click();
  const tabs = page.locator('.editor-tab');
  const main = tabs.filter({ hasText: 'main.mbt' });
  await expect(tabs).toHaveCount(1);
  const originalTab = await main.elementHandle();

  await app.openReview();
  await page.locator('#review-file-tree').locator('[data-path="src/main.mbt"]').click();
  const file = page.locator('[data-review-mode="file"]');
  const diff = mode => page.locator(`[data-diff-mode="${mode}"]`);
  const token = diff('token');
  await expect(tabs).toHaveCount(1);
  await expect(token).toHaveAttribute('aria-pressed', 'true');
  await expect(page.locator('#semantic-review-host[data-mode="token"]')).toBeVisible();
  const baselineReads = app.requests.filter(request => request.method === 'git.original_file').length;

  for (const mode of [file, diff('line'), file, diff('tree'), file, token, file]) {
    await mode.click();
    await expect(mode).toHaveAttribute('aria-pressed', 'true');
    await expect(tabs).toHaveCount(1);
    expect(await originalTab.evaluate(node => node.isConnected)).toBe(true);
  }
  expect(app.requests.filter(request => request.method === 'git.original_file')).toHaveLength(baselineReads);

  // Opening another review must not replace the first file's chosen surface.
  await page.locator('#review-file-tree').locator('[data-path="src/lib.mbt"]').click();
  await expect(tabs).toHaveCount(2);
  await expect(token).toHaveAttribute('aria-pressed', 'true');
  await main.click();
  await expect(file).toHaveAttribute('aria-pressed', 'true');
  await expect(page.locator('#viewer-host')).toBeVisible();
  await expect(page.locator('#viewer-host')).toContainText(/fn\s+main/);

  await token.click();
  await app.openQuickOpen();
  await page.getByRole('option', { name: /main\.mbt/ }).click();
  await expect(tabs).toHaveCount(2);
  await expect(file).toHaveAttribute('aria-pressed', 'true');
  await token.click();
  await expect(page.locator('#semantic-review-host[data-mode="token"]')).toBeVisible();
  expect(await originalTab.evaluate(node => node.isConnected)).toBe(true);
});
