import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const noticeText = 'Using the MoonBit 365 provider uploads request data to improve MoonBit 365.';

test('MoonBit 365 provider shows a one-time dismissible composer notice and API/Account privacy copy', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.hostSettings = {
    ...app.hostSettings,
    provider: 'moonbit365',
    providers: {
      ...app.hostSettings.providers,
      moonbit365: {
        api_url: 'https://seekmoon.moonbitlang.com/v1/deepseek/chat/completions',
        has_api_key: true,
      },
    },
  };
  await app.install();
  await app.goto();
  await app.openSession();

  const notice = page.locator('.composer-notice').filter({ hasText: noticeText });
  await expect(notice).toBeVisible();

  // "Switch provider" opens Settings -> Engine with the MoonBit 365 privacy hint.
  await notice.getByRole('button', { name: 'Switch provider', exact: true }).click();
  await expect(page.getByRole('tab', { name: 'Engine', exact: true })).toHaveAttribute('aria-selected', 'true');
  await expect(page.getByText(/Data is uploaded and used to improve MoonBit 365/)).toBeVisible();

  // Close Settings and verify the notice is still visible until explicitly dismissed.
  await page.keyboard.press('Escape');
  await expect(notice).toBeVisible();

  // Dismissing hides the notice and persists across page reloads.
  await notice.getByRole('button', { name: 'Got it', exact: true }).click();
  await expect(notice).toHaveCount(0);
  await expect.poll(() =>
    page.evaluate(() => localStorage.getItem('openseek.moonbit365_privacy_notice_dismissed'))
  ).toBe('true');

  await page.reload();
  await app.openSession();
  await expect(notice).toHaveCount(0);
});

test('MoonBit 365 signed-out setup guide replaces BYOK copy with MoonBit 365 privacy statement', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.hostSettings = {
    ...app.hostSettings,
    provider: 'moonbit365',
    providers: {
      ...app.hostSettings.providers,
      moonbit365: {
        has_api_key: false,
      },
    },
  };
  await app.install();
  await app.goto();
  await app.openSession();

  const modal = page.locator('#api-setup-dialog');
  await expect(modal).toBeVisible();
  await expect(modal.getByText(/Requests using the MoonBit 365 provider are uploaded and used to improve MoonBit 365/)).toBeVisible();
  await expect(modal.getByText(/does not provide a hosted API/)).toHaveCount(0);
});
