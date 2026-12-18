import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('Review filters paths and extensions, preserves the open diff, handles Back, and clears both filters', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.gitChanges.push(
    { path: 'docs/guide.md', index_status: ' ', worktree_status: 'M', kind: 'modified' },
    { path: 'LICENSE', index_status: ' ', worktree_status: 'M', kind: 'modified' },
  );
  await app.install();
  await app.goto();
  await app.openSession();
  await app.openReview();
  const changes = page.locator('#review-changes-body');
  const input = page.locator('#review-path-filter-input');
  const rows = changes.locator('[role="treeitem"][data-path]:not([aria-expanded])');
  const trigger = page.locator('#review-file-types-trigger');
  const menu = page.locator('#review-file-types');
  await expect(trigger).toHaveAttribute('popovertarget', 'review-file-types');
  expect(await trigger.evaluate((element) => element.popoverTargetElement?.id)).toBe('review-file-types');
  await expect(rows).toHaveCount(4);
  await expect(trigger).toHaveAccessibleName(/\S/);
  await expect(trigger).toHaveAccessibleDescription(/\S/);
  await expect(input).toHaveAccessibleDescription(/\S/);

  // The host's Back closes the browser-owned File types popover before any layer.
  const back = () => page.evaluate(() => !document.dispatchEvent(new Event('openseek-back', { cancelable: true })));
  expect(await back()).toBe(false);
  await trigger.click();
  await expect(menu).toBeVisible();
  expect(await back()).toBe(true);
  await expect(menu).toBeHidden();
  await expect(changes).toBeVisible();
  expect(await back()).toBe(false);

  // Path filter updates live, supports arrow-key navigation, clears on Escape, and preserves the open diff.
  await changes.locator('[data-path="src/main.mbt"]').click();
  const currentFile = page.locator('.viewer-breadcrumb .crumb-file');
  await expect(currentFile).toContainText('main.mbt');
  await input.fill('SRC/');
  await expect(rows).toHaveCount(2);
  const count = page.locator('.review-filter-controls').getByRole('status');
  await expect(count).toContainText(/\b2\D+4\b/);
  await expect(input).toBeFocused();
  await changes.locator('[data-path="src/main.mbt"]').press('ArrowDown');
  await expect(changes.locator('[data-path="src/lib.mbt"]')).toBeFocused();
  await expect(currentFile).toContainText('main.mbt');
  await page.keyboard.press('Enter');
  await expect(currentFile).toContainText('lib.mbt');
  await input.fill('docs/');
  await expect(rows).toHaveCount(1);
  await expect(rows).toContainText('guide.md');
  await expect(currentFile).toContainText('lib.mbt');
  await input.fill('does-not-exist');
  await expect(rows).toHaveCount(0);
  await expect(count).toContainText(/\b0\D+4\b/);
  await input.press('Escape');
  await expect(rows).toHaveCount(4);
  await expect(input).toBeFocused();
  await input.fill('.mbt');
  await expect(rows).toHaveCount(2);
  await page.getByRole('button', { name: 'Clear file filters' }).click();
  await expect(rows).toHaveCount(4);
  await expect(input).toHaveValue('');
  await expect(input).toBeFocused();

  // Combine extension checkboxes with paths and clear both filters.
  await trigger.click();
  await expect(menu).toBeVisible();
  await expect(menu.getByRole('checkbox', { name: '.mbt', exact: true })).toBeChecked();
  await expect(menu.getByRole('checkbox', { name: '.md', exact: true })).toBeChecked();
  await expect(menu.getByRole('checkbox', { name: 'No extension', exact: true })).toBeChecked();
  await expect(menu.locator('label').filter({ hasText: '.mbt' })).toContainText('2');
  await menu.getByRole('checkbox', { name: '.md', exact: true }).uncheck();
  await expect(menu).toBeVisible();
  await expect(rows).toHaveCount(3);
  await menu.getByRole('checkbox', { name: 'No extension', exact: true }).uncheck();
  await expect(rows).toHaveCount(2);
  await expect(trigger).toHaveAccessibleName(/\.mbt/);
  await menu.getByRole('checkbox', { name: '.mbt', exact: true }).focus();
  await page.keyboard.press('Escape');
  await expect(menu).toBeHidden();
  await expect(trigger).toBeFocused();
  await input.fill('docs/');
  await expect(rows).toHaveCount(0);
  await trigger.click();
  await menu.getByRole('checkbox', { name: '.md', exact: true }).check();
  await expect(rows).toHaveCount(1);
  await expect(rows).toContainText('guide.md');
  await trigger.click();
  await expect(menu).toBeHidden();
  await trigger.click();
  await expect(menu).toBeVisible();
  await input.click();
  await expect(menu).toBeHidden();
  await page.getByRole('button', { name: 'Clear file filters' }).click();
  await expect(rows).toHaveCount(4);
  await expect(input).toHaveValue('');
  await trigger.click();
  await menu.getByRole('checkbox', { name: '.mbt', exact: true }).uncheck();
  await menu.getByRole('checkbox', { name: '.md', exact: true }).uncheck();
  await menu.getByRole('checkbox', { name: 'No extension', exact: true }).uncheck();
  await expect(rows).toHaveCount(0);
  await expect(menu.getByRole('checkbox', { checked: true })).toHaveCount(0);
});
