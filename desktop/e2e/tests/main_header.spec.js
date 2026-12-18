import { test, expect } from './support/test.js';
import { openAccountMenu } from './support/account_menu.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function expectHeader(page, title) {
  await expect(page.locator('main > .topbar').getByRole('heading', { level: 1 })).toHaveText(title);
}

test('loading and failure retain the selected conversation title', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.liveSessions.push({ id: 'session-2', title: 'Second conversation', updated_at_ms: 2 });
  await app.install();
  await app.goto();
  await page.locator('.conversation-row[title="session-1"]').click();
  await expect(page.getByText('Browser result', { exact: true })).toBeVisible();
  let release;
  const pending = new Promise(resolve => { release = resolve; });
  const restore = app.onRpc('session.load', async () => {
    await pending;
    throw new Error('fixture unavailable');
  });
  const loadState = page.locator('.conversation-load-state');
  try {
    await page.locator('.conversation-row[title="session-2"]').click();
    await expect.poll(() => app.requests.some(r => r.method === 'session.load' && r.params.session === 'session-2')).toBe(true);
    await expect(loadState).toHaveAttribute('aria-busy', 'true');
    await expectHeader(page, 'Second conversation');
  } finally {
    release();
  }
  await expect(loadState).toContainText('fixture unavailable');
  await expectHeader(page, 'Second conversation');
  restore();
  await loadState.getByRole('button').click();
  await expect(page.getByText('Browser result', { exact: true })).toBeVisible();
  await expectHeader(page, 'Second conversation');
  const composer = page.locator('#task');
  await composer.fill('Keep my unfinished draft');
  for (const entry of ['settings', 'skills', 'scheduled']) {
    await openAccountMenu(page);
    await page.locator(`#sidebar-menu-${entry}`).click();
    await expect(page.getByRole('dialog')).toBeVisible();
    await page.keyboard.press('Escape');
    await expect(page.getByRole('dialog')).toBeHidden();
  }
  await expectHeader(page, 'Second conversation');
  await expect(composer).toHaveValue('Keep my unfinished draft');
});
