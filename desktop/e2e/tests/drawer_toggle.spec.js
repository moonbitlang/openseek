import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('panel toggle keeps its node and keyboard focus when opening and closing the drawer', { tag: '@motion' }, async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await app.openSession();
  const toggle = await page.getByRole('button', { name: 'Show panel', exact: true }).elementHandle();
  for (const open of [true, false, true, false]) {
    await toggle.focus();
    await page.keyboard.press('Enter');
    await expect.poll(() => toggle.evaluate(node => node.isConnected)).toBe(true);
    await expect(page.getByRole('button', { name: open ? 'Hide panel' : 'Show panel', exact: true })).toBeFocused();
  }
});
