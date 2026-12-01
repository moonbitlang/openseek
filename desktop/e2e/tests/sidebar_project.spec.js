import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('project focus preserves disclosure when opening Recent conversations', async ({ page }) => {
  await page.addInitScript(() => localStorage.setItem('openseek.work_sidebar_layout', 'recent'));
  const app = new DesktopBrowserHarness(page);
  app.workspaces.push('/other');
  app.liveSessions.push({ id: 'session-2', title: 'Second conversation', updated_at_ms: 2 });
  app.onRpc('session.list', (_request, next) => {
    const reply = next();
    reply.groups.push({
      workspace: '/other', name: 'other', session_root: '/other/.openseek', error: '',
      sessions: [{ id: 'session-3', title: 'Other project conversation', updated_at_ms: 3 }],
    });
    return reply;
  });
  app.onRpc('session.load', (request, next) => {
    const reply = next();
    reply.session.id = request.params.session;
    return reply;
  });
  await app.install();
  await app.goto();

  const recent = page.getByRole('button', { name: 'Recent conversations', exact: true });
  const recentId = await recent.getAttribute('aria-controls');
  const recentChats = page.locator(`[id=${JSON.stringify(recentId)}]`);
  const first = recentChats.getByRole('button', { name: 'Rabbita browser fixture', exact: true });
  const second = recentChats.getByRole('button', { name: 'Second conversation', exact: true });
  await first.click();
  await expect(first).toHaveAttribute('aria-current', 'true');

  const project = page.getByRole('button', { name: 'workspace', exact: true });
  await project.click();
  await expect(project).toHaveAttribute('aria-expanded', 'false');
  await second.click();
  await expect(second).toHaveAttribute('aria-current', 'true');
  await expect(project).toHaveAttribute('aria-expanded', 'false');

  const otherChat = recentChats.getByRole('button', { name: 'Other project conversation', exact: true });
  const otherProject = page.getByRole('button', { name: 'other', exact: true });
  await otherChat.click();
  await expect(otherChat).toHaveAttribute('aria-current', 'true');
  await expect(otherProject).toHaveAttribute('aria-expanded', 'false');

  await otherProject.click();
  await expect(otherProject).toHaveAttribute('aria-expanded', 'true');
  await first.click();
  await expect(project).toHaveAttribute('aria-expanded', 'true');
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
