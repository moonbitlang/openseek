import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('the approval mode is chosen per conversation and reaches agent.start', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await app.openSession();
  // A conversation is auto-reviewed until it chooses to ask.
  const trigger = page.locator('#openseek-approval-picker');
  await trigger.click();
  const menu = page.locator('#openseek-approval-picker-menu');
  await expect(menu).toBeVisible();
  const ask = menu.getByRole('option', { name: /Request approval/ });
  const review = menu.getByRole('option', { name: /Auto-review/ });
  await expect(review).toHaveAttribute('aria-selected', 'true');
  await ask.click();
  await expect(menu).toHaveCount(0);
  await expect(trigger).toBeFocused();
  await trigger.click();
  await expect(ask).toHaveAttribute('aria-selected', 'true');
  await menu.getByRole('option', { name: /Always approve/ }).click();
  await page.locator('#task').fill('Delete the old notes');
  await page.locator('#send').click();
  await expect
    .poll(() => app.requests.find(r => r.method === 'agent.start')?.params.approval)
    .toBe('always');
  await expect(trigger).toBeDisabled();
});
