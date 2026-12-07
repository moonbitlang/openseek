import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('keyboard completion cycles through enabled skills and attaches the selected skill', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.installedSkills = ['alpha', 'beta', 'disabled'].map(name => ({
    id: name, name, description: '', source: '', builtin: false, enabled: name !== 'disabled',
  }));
  await app.install();
  await app.goto();
  await app.openSession();
  const input = page.locator('#task');
  await input.fill('$');
  const labels = page.locator('.completion-item .completion-label');
  await expect(labels).toHaveText(['$alpha', '$beta']);
  const selected = page.locator('.completion-item.selected .completion-label');
  await expect(selected).toHaveText('$alpha');
  await input.press('ArrowUp');
  await expect(selected).toHaveText('$beta');
  await input.press('ArrowDown');
  await expect(selected).toHaveText('$alpha');
  await input.press('Enter');
  await expect(page.locator('.composer .mention-chip')).toContainText('alpha');
});
