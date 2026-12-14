import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('the sidebar project menu opens workspace settings from the keyboard', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  const row = page.locator('.workspace-row').filter({
    has: page.getByRole('button', { name: 'workspace', exact: true }),
  });
  const disclosure = row.getByRole('button', { name: 'workspace', exact: true });
  const menu = row.locator('.workspace-menu-button');
  await expect(row.locator('.workspace-host')).toHaveText('Test Mac');
  await disclosure.click();
  await disclosure.focus();
  await page.keyboard.press('Tab');
  await expect(menu).toBeFocused();
  await page.keyboard.press('Enter');
  await page.getByRole('menuitem', { name: 'Workspace settings' }).click();
  await expect(page.getByRole('dialog', { name: 'Workspace settings' })).toBeVisible();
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

test('pressing Escape cancels project drag and reorder failure reconciles with the host', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.workspaces = ['/alpha', '/beta', '/gamma'];
  await app.install();
  await app.goto();

  await expect.poll(() => projectLabels(page)).toEqual(['alpha', 'beta', 'gamma']);

  // Escape mid-drag cancels without sending workspace.reorder or toggling fold
  // when the mouse is released back over the dragged project header.
  const gammaDisclosure = page.getByRole('button', { name: 'gamma', exact: true });
  await expect(gammaDisclosure).toHaveAttribute('aria-expanded', 'true');
  const gammaBox = await gammaDisclosure.boundingBox();
  const dragCancel = await dragProject(page, 'gamma', 'alpha', 'before');
  await expect(dragCancel.targetProject).toHaveAttribute('data-drop-position', 'before');
  await page.keyboard.press('Escape');
  await page.mouse.move(gammaBox.x + gammaBox.width / 2, gammaBox.y + gammaBox.height / 2);
  await page.mouse.up();

  await expect(dragCancel.targetProject).not.toHaveAttribute('data-drop-position');
  await expect(gammaDisclosure).toHaveAttribute('aria-expanded', 'true');
  await expect.poll(() => projectLabels(page)).toEqual(['alpha', 'beta', 'gamma']);
  expect(app.requests.some(r => r.method === 'workspace.reorder')).toBe(false);

  // A refused reorder shows the failure notice and restores canonical host order.
  app.onRpc('workspace.reorder', () => ({ error: 'disk read-only' }));
  const dragFail = await dragProject(page, 'gamma', 'alpha', 'before');
  await expect(dragFail.targetProject).toHaveAttribute('data-drop-position', 'before');
  await page.mouse.up();

  await expect(page.getByText(/disk read-only/)).toBeVisible();
  await expect.poll(() => projectLabels(page)).toEqual(['alpha', 'beta', 'gamma']);
});

test('folded sidebar projects persist across reloads and auto-reveal when active', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.workspaces = ['/alpha', '/beta'];
  await app.install();
  await app.goto();

  const alpha = page.locator('.sidebar-project .workspace-disclosure').filter({
    hasText: 'alpha',
  });
  const beta = page.locator('.sidebar-project .workspace-disclosure').filter({
    hasText: 'beta',
  });
  await expect(alpha).toHaveAttribute('aria-expanded', 'true');
  await expect(beta).toHaveAttribute('aria-expanded', 'true');

  // Fold beta (inactive project) and verify it persists in localStorage.
  await beta.click();
  await expect(beta).toHaveAttribute('aria-expanded', 'false');

  // Reload the page: alpha stays expanded (active), beta stays folded.
  await app.goto();
  await expect(alpha).toHaveAttribute('aria-expanded', 'true');
  await expect(beta).toHaveAttribute('aria-expanded', 'false');

  // Activating a conversation inside folded beta auto-reveals beta.
  const betaRow = page.locator('.sidebar-project').filter({ hasText: 'beta' });
  await betaRow.locator('.workspace-row').hover();
  await betaRow.getByRole('button', { name: 'New conversation in this project', exact: true }).click();
  await expect(beta).toHaveAttribute('aria-expanded', 'true');

  // Unfold beta explicitly, reload, and verify it stays expanded.
  await beta.click();
  await expect(beta).toHaveAttribute('aria-expanded', 'false');
  await beta.click();
  await expect(beta).toHaveAttribute('aria-expanded', 'true');
  await app.goto();
  await expect(beta).toHaveAttribute('aria-expanded', 'true');
});
