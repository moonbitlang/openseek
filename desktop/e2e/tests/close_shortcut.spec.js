import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

// Replace only Proton's transport. The real shell, DOM focus, and xterm run
// in Chromium; macOS menu key-equivalent handling still needs a native test.
async function installDesktop(page, systemDark = false) {
  const app = new DesktopBrowserHarness(page);
  app.systemDark = systemDark;
  await app.install();
  await app.installNative();
  await page.goto('/index.html');
  await app.openSession();
  return app;
}

async function closeFocused(page) {
  await page.evaluate(() => window.desktopEvent('menu.command', {
    command_id: 'app.close_focused',
  }));
}

test('Launcher and dock tabs receive focus out of the composer and Close never closes the window', async ({ page }) => {
  const app = await installDesktop(page);
  app.gitChanges = [];
  const tabs = page.locator('.editor-tab');
  for (const name of ['Review', 'Files', 'Search']) {
    await page.getByRole('button', { name: 'Show panel', exact: true }).click();
    await page.getByRole('button', { name: new RegExp(`^${name} `) }).click();
    await expect(tabs).toHaveCount(1);
    if (name === 'Review') {
      await expect(page.locator('#review-changes-body')).toBeVisible();
    }
    if (name === 'Search') {
      await expect(page.locator('#workspace-search-input')).toBeFocused();
    }
    await closeFocused(page);
    await expect(tabs).toHaveCount(0);
    await expect(page.getByRole('button', { name: 'Show panel', exact: true })).toBeVisible();
  }

  // Selecting a dock tab moves focus out of the composer into the dock's Close shortcut scope.
  await page.getByRole('button', { name: 'Show panel', exact: true }).click();
  await page.getByRole('button', { name: /^Review / }).click();
  await expect(tabs).toHaveCount(1);
  const review = page.locator(`[id=${JSON.stringify(await tabs.getAttribute('id'))}]`);
  await page.getByTitle('New tab', { exact: true }).click();
  await page.getByRole('menu', { name: 'New tab', exact: true })
    .getByRole('menuitem', { name: 'Browse', exact: true }).click();
  await page.locator('#task').click();
  await review.click();
  await expect(review).toBeFocused();
  await page.locator('#task').click();
  await review.click();
  await expect(review).toBeFocused();
  await closeFocused(page);
  await expect(review).toHaveCount(0);
  await expect(tabs).toHaveCount(1);
  await closeFocused(page);
  await expect(tabs).toHaveCount(0);
  expect(app.requests.filter(request => request.method === 'app.close_window')).toEqual([]);
});

test('Close does not reach the window while the approval picker is open', async ({ page }) => {
  const app = await installDesktop(page);
  const requests = method => app.requests.filter(request => request.method === method);
  const trigger = page.locator('#openseek-approval-picker');
  const menu = page.locator('#openseek-approval-picker-menu');
  await trigger.click();
  await expect(menu).toBeVisible();
  await expect(trigger).toBeFocused();
  await expect(trigger).toHaveAttribute('aria-expanded', 'true');
  await closeFocused(page);
  expect(requests('app.close_window')).toHaveLength(0);
  await expect(menu).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(menu).toBeHidden();
  await expect(trigger).toHaveAttribute('aria-expanded', 'false');
  await expect(trigger).toBeFocused();
  await closeFocused(page);
  await expect.poll(() => requests('app.close_window').length).toBe(1);
});

test('Close follows terminal focus and keeps the remaining terminal usable', async ({ page }) => {
  const app = await installDesktop(page);
  const requests = method => app.requests.filter(request => request.method === method);
  await page.keyboard.press('Control+Backquote');
  const input = page.locator('.terminal-instance:visible .xterm-helper-textarea');
  await expect(input).toBeFocused();
  await expect.poll(() => requests('terminal.open').length).toBe(1);
  await page.locator('button.terminal-new').click();
  await expect.poll(() => requests('terminal.open').length).toBe(2);
  await expect(input).toBeFocused();

  await closeFocused(page);
  await expect(page.locator('.terminal-tab')).toHaveCount(1);
  await expect(input).toBeFocused();
  await expect.poll(() => requests('terminal.close').map(request => request.params.id))
    .toEqual(['terminal-2']);
  await page.keyboard.type('pwd');
  await expect.poll(() => requests('terminal.input')
    .filter(request => request.params.id === 'terminal-1')
    .map(request => request.params.data).join('')).toBe('pwd');

  await closeFocused(page);
  await expect(page.locator('.terminal-tab')).toHaveCount(0);
  await expect(input).toHaveCount(0);
  await expect.poll(() => requests('terminal.close').map(request => request.params.id))
    .toEqual(['terminal-2', 'terminal-1']);
  expect(requests('terminal.open')).toHaveLength(2);
  expect(requests('app.close_window')).toHaveLength(0);

  await page.locator('#task').click();
  await closeFocused(page);
  await expect.poll(() => requests('app.close_window').length).toBe(1);
});

// A native dialog can change CEF's media query without changing OS appearance.
test('desktop theme follows Proton and ignores browser color-scheme changes', async ({ page }) => {
  await page.emulateMedia({ colorScheme: 'light' });
  const app = await installDesktop(page, true);
  const root = page.locator('html');
  await expect(root).toHaveAttribute('data-theme', 'dark');
  await page.emulateMedia({ colorScheme: 'dark' });
  await page.emulateMedia({ colorScheme: 'light' });
  await expect(root).toHaveAttribute('data-theme', 'dark');
  app.systemDark = false;
  await page.evaluate(() => window.desktopEvent('openseek.app.system_appearance_changed', {}));
  await expect(root).toHaveAttribute('data-theme', 'light');
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await page.getByRole('tab', { name: 'Appearance', exact: true }).click();
  const theme = page.getByRole('group', { name: 'Theme', exact: true });
  await theme.getByRole('button', { name: 'Dark', exact: true }).click();
  await expect(root).toHaveAttribute('data-theme', 'dark');
  const queries = () => app.requests.filter(r => r.method === 'app.system_appearance').length;
  const before = queries();
  await page.evaluate(() => window.desktopEvent('openseek.app.system_appearance_changed', {}));
  await expect.poll(queries).toBe(before + 1);
  await expect(root).toHaveAttribute('data-theme', 'dark');
  await theme.getByRole('button', { name: 'System', exact: true }).click();
  await expect(root).toHaveAttribute('data-theme', 'light');
  await page.reload();
  await expect.poll(queries).toBe(before + 2);
  await expect(root).toHaveAttribute('data-theme', 'light');
});

test('web theme follows the browser without querying native appearance', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await page.emulateMedia({ colorScheme: 'dark' });
  await app.goto();
  await app.openSession();
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
  await page.emulateMedia({ colorScheme: 'light' });
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'light');
  expect(app.requests.some(r => r.method === 'app.system_appearance')).toBe(false);
});
