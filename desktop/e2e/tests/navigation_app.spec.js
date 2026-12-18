import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('switching Settings tabs preserves the unfinished engine API key', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  const engine = page.locator('#settings-tab-engine');
  await engine.click();
  const key = page.locator('#settings-panel-engine input[type="password"]');
  await key.fill('unfinished-settings-key');
  await page.locator('#settings-tab-general').click();
  await engine.click();
  await expect(key).toHaveValue('unfinished-settings-key');
});
