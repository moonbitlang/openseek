import { test, expect } from './support/test.js';
import { accountMenuTrigger, openAccountMenu } from './support/account_menu.js';
import { CloudHarness } from './support/cloud_harness.js';
import { openAccountSettings } from './support/settings.js';

test('desktop sign-in from sidebar and Settings handles cancel, timeout, and retry', async ({ page }) => {
  const cloud = new CloudHarness(page, { desktop: true, cached: false });
  cloud.authorization = Promise.withResolvers();
  let cancellation = Promise.withResolvers();
  cloud.pauseAuthorizationCancel = cancellation.promise;
  await cloud.install();
  await cloud.goto();
  const settings = page.getByRole('dialog', { name: 'Settings', exact: true });

  // Sidebar menu start + cancel.
  const menu = await openAccountMenu(page);
  const menuSignIn = menu.getByRole('menuitem', { name: 'Sign in', exact: true });
  const menuCancel = menu.getByRole('menuitem', { name: 'Cancel sign-in', exact: true });
  const cancelSidebar = page.getByRole('complementary').getByRole('button', { name: 'Cancel', exact: true });
  await menuSignIn.click();
  await expect(cancelSidebar).toBeEnabled();
  await openAccountMenu(page);
  await expect(settings).not.toBeVisible();
  await expect(menuCancel).toBeEnabled();
  expect(cloud.hostRequests.filter(request => request.method === 'auth.connect')).toHaveLength(1);
  await menuCancel.click();
  await expect(cancelSidebar).toBeDisabled();
  await openAccountMenu(page);
  await expect(menuCancel).toBeDisabled();
  await expect.poll(() => cloud.hostRequests.filter(request => request.method === 'auth.cancel').length).toBe(1);
  cancellation.resolve();
  await expect(cancelSidebar).toBeHidden();
  await openAccountMenu(page);
  await expect(menuSignIn).toBeEnabled();
  await expect(page.getByRole('complementary').getByRole('alert')).toHaveCount(0);
  await page.keyboard.press('Escape');

  // Settings timeout -> retryable.
  const account = await openAccountSettings(page);
  const signIn = account.getByRole('button', { name: 'Sign in', exact: true });
  const cancel = account.getByRole('button', { name: 'Cancel', exact: true });
  cloud.authorization = null;
  cloud.authorizationError = { status: 'timed_out' };
  await signIn.click();
  await expect(account.getByRole('alert')).toHaveText("Sign-in wasn't completed. Try again.");
  await expect(account.getByText('Problem', { exact: true })).toHaveCount(0);
  await expect(signIn).toBeEnabled();
  cloud.authorizationError = null;

  // Settings cancel + fresh attempt succeeds.
  cloud.authorization = Promise.withResolvers();
  cancellation = Promise.withResolvers();
  cloud.pauseAuthorizationCancel = cancellation.promise;
  await signIn.click();
  await expect(cancel).toBeEnabled();
  await cancel.click();
  await expect(cancel).toBeDisabled();
  await expect.poll(() => cloud.hostRequests.filter(request => request.method === 'auth.cancel').length).toBe(2);
  cancellation.resolve();
  await expect(signIn).toBeEnabled();
  await expect(account.getByRole('alert')).toHaveCount(0);

  cloud.authorization = Promise.withResolvers();
  await signIn.click();
  await expect(cancel).toBeEnabled();
  expect(cloud.hostRequests.filter(request => request.method === 'auth.connect')).toHaveLength(4);
  cloud.authorization.resolve();
  await expect(accountMenuTrigger(page)).toHaveAccessibleName('octocat');
  await expect(account.getByRole('button', { name: 'Sign out', exact: true })).toBeVisible();
  expect(await page.evaluate(() => window.cloudUnhandledRejections)).toEqual([]);
});
