import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('project focus preserves disclosure when opening Recent conversations', async ({ page }) => {
  await page.addInitScript(() => localStorage.setItem('openseek.work_sidebar_layout', 'recent'));
  const app = new DesktopBrowserHarness(page);
  app.workspaces.push('/other');
  app.liveSessions.push({ id: 'session-2', title: 'Second conversation', updated_at_ms: 2 });
  app.onRpc('session.list', (_, next) => ({
    groups: [...next().groups, {
      workspace: '/other', name: 'other', session_root: '/other/.openseek', error: '',
      sessions: [{ id: 'session-3', title: 'Other project conversation', updated_at_ms: 3 }],
    }],
  }));
  app.onRpc('session.load', (request, next) => {
    const reply = next();
    reply.session.id = request.params.session;
    return reply;
  });
  await app.install();
  await app.goto();

  const button = name => page.getByRole('button', { name, exact: true });
  const recentId = await button('Recent conversations').getAttribute('aria-controls');
  const recent = page.locator(`[id=${JSON.stringify(recentId)}]`);
  const openChat = async name => {
    const chat = recent.getByRole('button', { name, exact: true });
    await chat.click();
    await expect(chat).toHaveAttribute('aria-current', 'true');
  };

  await openChat('Rabbita browser fixture');
  await button('workspace').click();
  await expect(button('workspace')).toHaveAttribute('aria-expanded', 'false');
  await openChat('Second conversation');
  await expect(button('workspace')).toHaveAttribute('aria-expanded', 'false');
  await openChat('Other project conversation');
  await expect(button('other')).toHaveAttribute('aria-expanded', 'false');

  await button('other').click();
  await expect(button('other')).toHaveAttribute('aria-expanded', 'true');
  await openChat('Rabbita browser fixture');
  await expect(button('workspace')).toHaveAttribute('aria-expanded', 'true');
});

test('project host yields its right-aligned slot to pointer and keyboard actions', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  const row = page.locator('.workspace-row').filter({
    has: page.getByRole('button', { name: 'workspace', exact: true }),
  });
  const host = row.locator('.workspace-host');
  const disclosure = row.getByRole('button', { name: 'workspace', exact: true });
  const menu = row.locator('.workspace-menu-button');
  const newChat = row.getByTitle('New conversation in this project');
  await expect(row.locator('[data-slot="context-menu-trigger"] .workspace-disclosure')).toBeVisible();
  await expect(host).toHaveText('Test Mac');
  await expect(menu).toBeHidden();
  await expect(newChat).toBeHidden();
  const idle = await row.boundingBox();
  const titleBounds = await disclosure.boundingBox();

  await row.hover();
  await expect(host).toBeHidden();
  await expect(menu).toBeVisible();
  await expect(newChat).toBeVisible();
  expect(await disclosure.boundingBox()).toEqual(titleBounds);
  expect(await row.boundingBox()).toEqual(idle);
  await disclosure.click();
  await page.mouse.move(1400, 850);
  await expect(host).toBeVisible();
  await expect(menu).toBeHidden();

  // A keyboard user can reach both controls; moving into the floating menu
  // must not bring host text back underneath the still-open trigger.
  await disclosure.focus();
  await page.keyboard.press('Tab');
  await expect(menu).toBeFocused();
  await expect(host).toBeHidden();
  await page.keyboard.press('Tab');
  await expect(newChat).toBeFocused();
  await page.keyboard.press('Shift+Tab');
  await page.keyboard.press('Enter');
  await expect(page.getByRole('menuitem', { name: 'Workspace settings' })).toBeVisible();
  await expect(host).toBeHidden();
  await expect(menu).toBeVisible();
  await page.getByRole('menuitem', { name: 'Workspace settings' }).click();
  await expect(page.getByRole('dialog', { name: 'Workspace settings' })).toBeVisible();
});
