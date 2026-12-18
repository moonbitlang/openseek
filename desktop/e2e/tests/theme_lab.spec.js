import { test, expect } from './support/test.js';
import { openThemeLab } from '../../dev/theme-lab.mjs';

test('Theme Lab applies palettes to the real app without remounting its draft or editor', async ({ page }) => {
  const app = await openThemeLab(page);
  const preview = page.frameLocator('#preview');
  const composer = preview.locator('#task');
  await composer.fill('Keep this unsent draft');
  const editor = await preview.locator('#viewer-host').elementHandle();
  await expect(preview.locator('.editor-tab').filter({ hasText: 'main.mbt' })).toBeVisible();

  await page.locator('[data-mode="light"]').click();
  await expect(preview.locator('html')).toHaveAttribute('data-theme', 'light');
  await page.locator('#preset').selectOption('light-github');
  const canvas = page.locator('#hex-bg-canvas');
  const original = await canvas.inputValue();
  const custom = '#123abc';
  await canvas.fill(custom);
  await page.locator('#compare').check();
  await page.locator('#compare').uncheck();
  await page.context().grantPermissions(['clipboard-read', 'clipboard-write']);
  await page.locator('#copy').click();
  await expect.poll(() => page.evaluate(async () => (await navigator.clipboard.readText()).toLowerCase())).toContain(custom);
  await page.locator('#reset').click();
  await expect(canvas).toHaveValue(original);
  await expect(composer).toHaveValue('Keep this unsent draft');
  expect(await editor.evaluate(el => el.isConnected)).toBe(true);

  // Palette edits must reach the running preview without replacing the terminal.
  await preview.locator('button.terminal-toggle').click();
  await expect.poll(() => app.requests.filter(r => r.method === 'terminal.open').length).toBe(1);
  app.notify('terminal.output', { id: 'terminal-1', sequence: 1, data: Buffer.from('PALETTE_PREVIEW\r\n').toString('base64') });
  const terminal = preview.locator('.terminal-instance:visible');
  await expect(terminal.locator('.xterm-rows')).toContainText('PALETTE_PREVIEW');
  const emulator = await terminal.locator('.xterm').elementHandle();
  await terminal.evaluate(() => {
    window.paletteChanged = false;
    window.addEventListener('theme-lab-palette', () => { window.paletteChanged = true; }, { once: true });
  });
  await page.locator('#hex-bg-surface').fill('#f0e4d0');
  await expect.poll(() => terminal.evaluate(() => window.paletteChanged)).toBe(true);
  await expect(terminal.locator('.xterm-rows')).toContainText('PALETTE_PREVIEW');
  expect(await emulator.evaluate(el => el.isConnected)).toBe(true);

  await page.locator('[data-mode="dark"]').click();
  await expect(preview.locator('#viewer-host [data-theme]').first()).toHaveAttribute('data-theme', 'dark');
  await expect(composer).toHaveValue('Keep this unsent draft');
  await preview.getByRole('button', { name: 'Settings', exact: true }).click();
  await preview.getByRole('tab', { name: 'Appearance', exact: true }).click();
  await expect(preview.getByRole('group', { name: 'Theme', exact: true })).toBeVisible();
});

test('opening the HTML directly explains how to launch the real preview', async ({ page }) => {
  await page.goto(new URL('../../dev/theme-lab.html', import.meta.url).href);
  await expect(page.locator('#preview-help')).toContainText('node desktop/dev/theme-lab.mjs');
  await expect(page.locator('#preview')).toBeHidden();
  await page.locator('[data-mode="light"]').click();
  await page.locator('#preset').selectOption('light-github');
  await expect(page.locator('#hex-bg-canvas')).toBeEditable();
});

test.describe('a localized browser', () => {
  test.use({ locale: 'zh-CN' });

  test('the real preview opens its demo file independently of translated tooltips', async ({ page }) => {
    await openThemeLab(page);
    await expect(page.frameLocator('#preview').locator('.editor-tab').filter({ hasText: 'main.mbt' })).toBeVisible();
  });
});
