import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { LocalConsoleHarness } from './support/local_console_harness.js';

test('the local console rechecks deleted and restored projects when the tab becomes visible', async ({ page, baseURL }) => {
  const local = new LocalConsoleHarness(page, baseURL);
  let missing = [];
  local.device.onRpc('workspace.list', (_, next) => ({ ...next(), missing }));
  await local.install();
  await local.goto();
  const create = local.device.projectRow('/workspace', 'remote.host').getByTestId('new-project-conversation');
  await expect(create).toBeEnabled();

  const revisit = () => page.evaluate(() => {
    Object.defineProperty(document, 'hidden', { configurable: true, value: true });
    document.dispatchEvent(new Event('visibilitychange'));
    delete document.hidden;
    document.dispatchEvent(new Event('visibilitychange'));
  });
  missing = ['/workspace'];
  await revisit();
  await expect(create).toBeDisabled();
  missing = [];
  await revisit();
  await expect(create).toBeEnabled();
});

test('a missing local project cannot start a chat but can still be detached', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.workspaces = ['/gone', '/workspace'];
  app.onRpc('workspace.list', (_, next) => ({ ...next(), missing: ['/gone'] }));
  app.onRpc('workspace.remove', async ({ params }) => {
    app.workspaces = app.workspaces.filter(path => path !== params.path);
    await app.emitNative('openseek.workspace.changed', { workspaces: app.projects() });
    return { workspaces: app.projects() };
  });
  await app.install();
  await app.installNative();
  await page.goto('/index.html');

  const missing = app.projectRow('/gone', 'local');
  const healthy = app.projectRow('/workspace', 'local');
  await expect(missing.getByTestId('new-project-conversation')).toBeDisabled();
  await expect(healthy.getByTestId('new-project-conversation')).toBeEnabled();
  await missing.click({ button: 'right' });
  await page.getByRole('menuitem', { disabled: false }).click();
  await expect(missing).toHaveCount(0);
  await expect(healthy.getByTestId('new-project-conversation')).toBeEnabled();
});

test('the sidebar project menu opens workspace settings from the keyboard', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  const row = page.locator('.workspace-row').filter({
    has: page.getByRole('button', { name: 'workspace', exact: true }),
  });
  const disclosure = row.getByRole('button', { name: 'workspace', exact: true });
  const menu = row.locator('[id$=":actions-trigger"]');
  await expect(row.locator('.workspace-host')).toHaveText('Test Mac');
  await disclosure.click();
  await disclosure.focus();
  await page.keyboard.press('Tab');
  await expect(menu).toBeFocused();
  await page.keyboard.press('Enter');
  await page.getByRole('menuitem', { name: 'Workspace settings' }).click();
  await expect(page.locator('#workspace-settings-dialog')).toBeVisible();
});

async function projectLabels(page) {
  return page.locator('.sidebar-project .workspace-disclosure > .sidebar-label').allTextContents();
}

async function dragProject(page, sourceLabel, targetLabel, edge) {
  const sourceButton = page.locator('.sidebar-project .workspace-disclosure').filter({
    hasText: sourceLabel,
  });
  const targetProject = page.locator('.sidebar-project').filter({
    has: page.locator('.workspace-disclosure > .sidebar-label', { hasText: targetLabel }),
  });
  const sourceBox = await sourceButton.boundingBox();
  const targetBox = await targetProject.boundingBox();
  expect(sourceBox).not.toBeNull();
  expect(targetBox).not.toBeNull();
  const startX = sourceBox.x + sourceBox.width / 2;
  const startY = sourceBox.y + sourceBox.height / 2;
  const endY = edge === 'before'
    ? targetBox.y + Math.min(8, targetBox.height * 0.25)
    : targetBox.y + targetBox.height - Math.min(8, targetBox.height * 0.25);

  await page.mouse.move(startX, startY);
  await page.mouse.down();
  // Cross the 5px threshold first, then move onto the target band.
  await page.mouse.move(startX, startY + (endY > startY ? 10 : -10), { steps: 3 });
  await page.mouse.move(startX, endY, { steps: 8 });
  return { startX, endY, targetProject };
}

test('dragging sidebar projects reorders them, persists via workspace.reorder, and preserves click-to-fold', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.workspaces = ['/alpha', '/beta', '/gamma'];
  await app.install();
  await app.goto();

  await expect.poll(() => projectLabels(page)).toEqual(['alpha', 'beta', 'gamma']);

  const gammaDisclosure = page.locator('.sidebar-project .workspace-disclosure').filter({
    hasText: 'gamma',
  });
  await expect(gammaDisclosure).toHaveAttribute('aria-expanded', 'true');

  // Drag gamma above alpha.
  const dragUp = await dragProject(page, 'gamma', 'alpha', 'before');
  await expect(dragUp.targetProject).toHaveAttribute('data-drop-position', 'before');
  await page.mouse.up();

  await expect.poll(() => projectLabels(page)).toEqual(['gamma', 'alpha', 'beta']);
  // Dragging must not toggle the dragged project's disclosure state.
  await expect(gammaDisclosure).toHaveAttribute('aria-expanded', 'true');
  await expect.poll(() => app.requests.filter(r => r.method === 'workspace.reorder').length).toBe(1);
  expect(app.requests.find(r => r.method === 'workspace.reorder')?.params).toEqual({
    paths: ['/gamma', '/alpha', '/beta'],
  });

  // Drag gamma back after beta.
  const dragDown = await dragProject(page, 'gamma', 'beta', 'after');
  await expect(dragDown.targetProject).toHaveAttribute('data-drop-position', 'after');
  await page.mouse.up();

  await expect.poll(() => projectLabels(page)).toEqual(['alpha', 'beta', 'gamma']);
  await expect.poll(() => app.requests.filter(r => r.method === 'workspace.reorder').length).toBe(2);
  expect(app.requests.filter(r => r.method === 'workspace.reorder')[1]?.params).toEqual({
    paths: ['/alpha', '/beta', '/gamma'],
  });

  // A normal click without dragging still toggles fold/unfold.
  await gammaDisclosure.click();
  await expect(gammaDisclosure).toHaveAttribute('aria-expanded', 'false');
});
