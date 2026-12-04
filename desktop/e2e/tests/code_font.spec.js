import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('code font updates mounted code surfaces and persists locally', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents[1].item.payload.content = [
    '# Browser result',
    '',
    'Rendered **successfully** with `Rabbita 0.15`.',
    '',
    '```moonbit',
    'fn main {',
    '  println("code font")',
    '}',
    '```',
  ].join('\n');
  await app.install();
  await app.goto();
  await app.openSession();
  await app.openQuickOpen();
  await page.getByRole('option', { name: /main\.mbt/ }).click();

  const source = page.locator('#viewer-host .view-lines .view-line').first();
  await expect(source).toBeVisible();

  await app.openReview();
  await page.getByRole('treeitem', { name: /View diff: src\/main\.mbt/ }).click();
  await page.getByRole('button', { name: 'Line diff', exact: true }).click();
  const diff = page.locator('#diff-editor-host .view-lines .view-line').first();
  await expect(diff).toBeVisible();
  const fileReads = app.requests.filter(request =>
    request.method === 'fs.read_file' || request.method === 'git.original_file').length;

  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  const input = page.getByRole('textbox', { name: 'Code font', exact: true });
  await input.fill('Courier New');
  await input.press('Tab');

  await expect.poll(() => page.locator('html').evaluate(element =>
    getComputedStyle(element).getPropertyValue('--font-family-code')))
    .toContain('Courier New');
  await expect.poll(() => source.evaluate(element => getComputedStyle(element).fontFamily))
    .toContain('Courier New');
  await expect.poll(() => diff.evaluate(element => getComputedStyle(element).fontFamily))
    .toContain('Courier New');
  await expect(page.locator('.inline-code').first()).toHaveCSS('font-family', /Courier New/);
  await expect(page.locator('.chat-code-block pre').first()).toHaveCSS('font-family', /Courier New/);
  expect(app.requests.filter(request =>
    request.method === 'fs.read_file' || request.method === 'git.original_file')).toHaveLength(fileReads);

  await page.getByRole('dialog', { name: 'Settings', exact: true })
    .getByRole('button', { name: 'Dismiss', exact: true }).click();
  await page.getByRole('button', { name: 'File view', exact: true }).click();
  await expect(source).toBeVisible();
  await expect(source).toHaveCSS('font-family', /Courier New/);

  await page.reload();
  await expect.poll(() => page.locator('html').evaluate(element =>
    getComputedStyle(element).getPropertyValue('--font-family-code')))
    .toContain('Courier New');
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await expect(page.getByRole('textbox', { name: 'Code font', exact: true }))
    .toHaveValue('Courier New');
  await page.getByRole('textbox', { name: 'Code font', exact: true }).fill('');
  await page.getByRole('textbox', { name: 'Code font', exact: true }).press('Tab');
  await expect.poll(() => page.locator('html').evaluate(element => {
    const style = getComputedStyle(element);
    return style.getPropertyValue('--font-family-code').trim() ===
      style.getPropertyValue('--font-family-mono').trim();
  })).toBe(true);
});
