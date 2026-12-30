import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function mockPlatform(page, { platform, userAgentDataPlatform }) {
  await page.addInitScript(({ platform, userAgentDataPlatform }) => {
    Object.defineProperty(navigator, 'userAgentData', {
      configurable: true,
      get: () => ({ platform: userAgentDataPlatform }),
    });
    Object.defineProperty(navigator, 'platform', {
      configurable: true,
      get: () => platform,
    });
  }, { platform, userAgentDataPlatform });
}

test('Cmd+/ toggles the keyboard shortcuts dialog on macOS and Escape closes it', async ({ page }) => {
  await mockPlatform(page, { platform: 'MacIntel', userAgentDataPlatform: 'macOS' });
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();

  const dialog = page.locator('#keyboard-shortcuts-dialog');
  await expect(dialog).toBeHidden();

  await page.keyboard.press('Meta+/');
  await expect(dialog).toBeVisible();
  await expect(dialog.getByRole('listitem').first()).toBeVisible();

  // Pressing Cmd+/ again toggles the dialog closed.
  await page.keyboard.press('Meta+/');
  await expect(dialog).toBeHidden();

  // Cmd+? also opens the dialog, and Escape closes it.
  await page.keyboard.press('Meta+Shift+/');
  await expect(dialog).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(dialog).toBeHidden();
});

test('Settings opens the keyboard shortcuts dialog above Settings and returns cleanly on close', async ({ page }) => {
  await mockPlatform(page, { platform: 'MacIntel', userAgentDataPlatform: 'macOS' });
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();

  await page.keyboard.press('Meta+.');
  const settings = page.getByRole('dialog', { name: 'Settings', exact: true });
  await expect(settings).toBeVisible();

  await settings.getByRole('button', { name: /View shortcuts/ }).click();
  const shortcuts = page.locator('#keyboard-shortcuts-dialog');
  await expect(shortcuts).toBeVisible();

  await page.keyboard.press('Escape');
  await expect(shortcuts).toBeHidden();
  await expect(settings).toBeVisible();
});

test('a modifier key preserves focus after cancelling path editing in a stacked project picker', async ({ page }) => {
  await mockPlatform(page, { platform: 'Win32', userAgentDataPlatform: 'Windows' });
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.installNative();
  await page.goto('/index.html');
  await app.projectRow('/workspace', 'local').waitFor();

  const shortcuts = page.locator('#keyboard-shortcuts-dialog:modal');
  await page.keyboard.press('Control+/');
  await expect(shortcuts).toBeVisible();
  await page.keyboard.press('Control+o');
  const picker = page.locator('#project-picker-dialog:modal');
  await expect(picker.locator('#project-picker-confirm')).toBeEnabled();
  const path = page.locator('#project-picker-path-input');
  await page.keyboard.press('Control+l');
  await expect(path).toBeFocused();
  await page.keyboard.press('Escape');
  await expect(path).toHaveCount(0);
  await expect(picker).toBeVisible();
  await expect(shortcuts).toBeVisible();

  // Shift alone must leave the browser's starting point for Shift+Tab intact.
  const before = await page.evaluateHandle(() => document.activeElement);
  await page.keyboard.press('Shift');
  await expect.poll(() => before.evaluate(el => el === document.activeElement)).toBe(true);
});
