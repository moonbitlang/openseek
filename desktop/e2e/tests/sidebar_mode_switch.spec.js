import { test, expect } from './support/test.js';
import { CloudHarness } from './support/cloud_harness.js';

test('unified sidebar switches between Cloud and device conversations and records history', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.meStatus = 200;
  await cloud.install();
  await cloud.goto();
  await cloud.open();
  const task = page.locator('#task');
  await task.fill('Cloud draft');

  const local = page.getByRole('button', { name: 'Rabbita browser fixture', exact: true });
  await local.click();
  await expect(page.locator('#transcript').getByText('Browser result', { exact: true })).toBeVisible();
  const workURL = page.url();
  await task.fill('Local draft');

  await cloud.open();
  await expect(page).toHaveURL(/\/cloud\/session\//);

  // Back returns to the previous Work conversation with its draft intact.
  await page.goBack();
  await expect(page).toHaveURL(workURL);
  await expect(task).toHaveValue('Local draft');
  expect(cloud.postCount).toBe(0);
});
