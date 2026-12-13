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

  const dialog = page.getByRole('dialog', { name: 'Keyboard shortcuts', exact: true });
  await expect(dialog).toBeHidden();

  await page.keyboard.press('Meta+/');
  await expect(dialog).toBeVisible();
  await expect(dialog).toContainText('Quick open files');
  await expect(dialog).toContainText('⌘');

  // Pressing Cmd+/ again toggles the dialog closed.
  await page.keyboard.press('Meta+/');
  await expect(dialog).toBeHidden();

  // Cmd+? also opens the dialog, and Escape closes it.
  await page.keyboard.press('Meta+Shift+/');
  await expect(dialog).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(dialog).toBeHidden();
});

test('Ctrl+/ opens the shortcuts dialog with Ctrl labels on non-Apple platforms', async ({ page }) => {
  await mockPlatform(page, { platform: 'Win32', userAgentDataPlatform: 'Windows' });
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();

  await page.keyboard.press('Control+/');
  const dialog = page.getByRole('dialog', { name: 'Keyboard shortcuts', exact: true });
  await expect(dialog).toBeVisible();
  await expect(dialog).toContainText('Ctrl');
  await expect(dialog).not.toContainText('⌘');

  await dialog.getByRole('button', { name: 'Close', exact: true }).click();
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
  const shortcuts = page.getByRole('dialog', { name: 'Keyboard shortcuts', exact: true });
  await expect(shortcuts).toBeVisible();

  await page.keyboard.press('Escape');
  await expect(shortcuts).toBeHidden();
  await expect(settings).toBeVisible();
});
