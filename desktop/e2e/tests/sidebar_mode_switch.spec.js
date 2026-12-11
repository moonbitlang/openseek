import { test, expect, sidebarMode } from './support/test.js';
import { CloudHarness } from './support/cloud_harness.js';

test('the Chat/Work switch moves the main column and records history', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.meStatus = 200;
  await cloud.install();
  await cloud.goto();
  await cloud.open();
  const task = page.locator('#task');
  await task.fill('Cloud draft');

  await sidebarMode(page, 'Desktop').click();
  await expect(page).toHaveURL(/\/device\/device-a\/chat\/draft\/%2Fworkspace$/);
  const local = page.getByRole('button', { name: 'Rabbita browser fixture', exact: true });
  await local.click();
  await expect(page.locator('#transcript').getByText('Browser result', { exact: true })).toBeVisible();
  const workURL = page.url();
  await task.fill('Local draft');

  await sidebarMode(page, 'Cloud').click();
  await expect(page).toHaveURL(/\/cloud$/);

  // Back returns to the previous Work conversation with its draft and list.
  await page.goBack();
  await expect(page).toHaveURL(workURL);
  await expect(sidebarMode(page, 'Desktop')).toHaveAttribute('aria-pressed', 'true');
  await expect(task).toHaveValue('Local draft');
  expect(cloud.postCount).toBe(0);
});
