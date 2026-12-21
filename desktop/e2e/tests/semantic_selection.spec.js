import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('closing the follow-up menu does not steal focus back from the composer', async ({ page }) => {
  await page.clock.install();
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await app.openSession();
  const composer = page.locator('#task');
  await composer.fill('Start a turn');
  await page.locator('#send').click();
  const choice = page.locator('#composer-followup-select');
  await expect(choice).toBeVisible();
  await composer.fill('Queued draft to preserve');
  await choice.click();
  const menu = page.locator('#composer-followup-select-menu');
  await expect(menu).toBeVisible();

  // Put the user's next focus change between selection and the closing paint.
  // Enter must still reach the composer when that paint eventually completes.
  await page.clock.pauseAt(await page.evaluate(() => Date.now()) + 100);
  await page.getByRole('option', { name: 'Queue next', exact: true }).click();
  await composer.focus();
  await page.clock.runFor(32);
  await expect(menu).toBeHidden();
  await expect(composer).toBeFocused();
  await page.clock.resume();
  await page.keyboard.press('Enter');
  await expect(page.locator('.queued-input-row')).toContainText('Queued draft to preserve');
  expect(app.requests.filter(request => request.method === 'agent.steer')).toHaveLength(0);
});

