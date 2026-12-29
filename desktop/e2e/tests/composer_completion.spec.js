import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('keyboard completion cycles through enabled skills and attaches the selected skill', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.skillInventory.installed = ['alpha', 'beta', 'disabled'].map(name => ({
    item: { id: name, name, description: '', source: '', builtin: false, enabled: name !== 'disabled' },
    management: 'manage',
    market: null,
    can_update: false,
  }));
  await app.install();
  await app.goto();
  await app.openSession();
  const input = page.locator('#task');
  await input.fill('$');
  const labels = page.locator('.completion-item .completion-label');
  await expect(labels).toHaveText(['$alpha', '$beta']);
  // Accept the wrapped selection to observe which skill the keyboard chose.
  await input.press('ArrowUp');
  await input.press('Enter');
  const chips = page.locator('.composer .mention-chip');
  await expect(chips).toContainText('beta');
  await input.fill('$');
  await expect(labels).toHaveText(['$alpha', '$beta']);
  await input.press('ArrowUp');
  await input.press('ArrowDown');
  await input.press('Enter');
  await expect(chips.filter({ hasText: 'alpha' })).toBeVisible();
});
