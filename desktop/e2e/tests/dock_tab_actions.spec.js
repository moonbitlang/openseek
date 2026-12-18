import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function openTabs(page, names) {
  const app = new DesktopBrowserHarness(page);
  app.searchFiles = names.map(name => `src/${name}.mbt`);
  for (const path of app.searchFiles) app.workingFiles[path] = 'fn main {}\n';
  await app.install();
  await app.goto();
  await app.openSession();
  for (const name of names) {
    await app.openQuickOpen();
    await page.locator('#quick-open-input').fill(name);
    await page.getByRole('option', { name: new RegExp(`${name}\\.mbt`) }).click();
    await expect(page.locator('.crumb-file')).toContainText(`${name}.mbt`);
  }
  return app;
}

test('Close to the Left is relative to the context tab, across file and picker tabs', async ({ page }) => {
  const app = await openTabs(page, ['alpha', 'bravo', 'charlie']);
  await app.openReview();
  await page.locator('.panel-expand').click();
  const tabs = page.locator('.editor-tab');
  const review = page.locator('#review-changes-body');
  await tabs.filter({ hasText: 'bravo.mbt' }).click({ button: 'right' });
  await expect(review).toBeVisible();
  const menu = page.locator('#tab-actions-content');
  await expect(menu).toBeVisible();
  await menu.getByRole('menuitem', { name: 'Close to the Left', exact: true }).click();
  await expect(menu).toBeHidden();
  await expect(tabs).toHaveCount(3);
  await expect(tabs.filter({ hasText: 'alpha.mbt' })).toHaveCount(0);
  await expect(tabs.filter({ hasText: 'bravo.mbt' })).toBeVisible();
  await expect(tabs.filter({ hasText: 'charlie.mbt' })).toBeVisible();
  await expect(review).toBeVisible();
  await expect(page.locator('.editor')).toBeFocused();
  await expect(page.locator('.panel-expand')).toHaveAttribute('aria-pressed', 'true');
});

test('tab menu replaces sidebar menus, preserves selection and supports keyboard range actions', async ({ page }) => {
  await openTabs(page, ['alpha', 'bravo']);
  const tabs = page.locator('.editor-tab');
  const menu = page.locator('#tab-actions-content');
  await tabs.first().click({ button: 'right' });
  await expect(menu.getByRole('menuitem', { name: 'Close to the Left' })).toBeDisabled();
  await expect(menu.getByRole('menuitem', { name: 'Close to the Right' })).toBeEnabled();
  const currentFile = page.locator('.crumb-file');
  await expect(currentFile).toContainText('bravo.mbt');
  await page.locator('.workspace-row').first().click({ button: 'right' });
  await expect(page.locator('#sidebar-row-menu-content')).toBeVisible();
  await expect(menu).toBeHidden();
  await tabs.first().click({ button: 'right' });
  await expect(page.locator('#sidebar-row-menu-content')).toBeHidden();
  await expect(menu).toBeVisible();
  await expect(currentFile).toContainText('bravo.mbt');
  await page.keyboard.press('Escape');
  await tabs.last().focus();
  await page.keyboard.press('Shift+F10');
  await expect(menu).toBeVisible();
  await expect(menu.getByRole('menuitem', { name: 'Close to the Right' })).toBeDisabled();
  await menu.getByRole('menuitem', { name: 'Close Others', exact: true }).click();
  await expect(tabs).toHaveCount(1);
  await tabs.first().click({ button: 'right' });
  for (const name of ['Close Others', 'Close to the Left', 'Close to the Right']) {
    await expect(menu.getByRole('menuitem', { name, exact: true })).toBeDisabled();
  }
  await menu.getByRole('menuitem', { name: 'Close All', exact: true }).click();
  await expect(tabs).toHaveCount(0);
  await expect(page.locator('.dock-launcher')).toBeVisible();
});

test('keyboard tab actions keep their target until the mouse moves', async ({ page }) => {
  await openTabs(page, ['alpha', 'bravo']);
  const tabs = page.locator('.editor-tab');
  const menu = page.locator('#tab-actions-content');
  const close = menu.getByRole('menuitem', { name: 'Close', exact: true });
  const closeAll = menu.getByRole('menuitem', { name: 'Close All', exact: true });

  const alpha = tabs.filter({ hasText: 'alpha.mbt' });
  await alpha.press('Shift+F10');
  await closeAll.hover();
  await page.keyboard.press('Home');
  await expect(close).toBeFocused();

  // WebKit's automated mouse reports zero movement even when its position changes.
  await closeAll.dispatchEvent('mousemove', { movementX: 0, movementY: 0 });
  await expect(close).toBeFocused();
  await closeAll.dispatchEvent('mousemove', { movementX: 1 });
  await expect(closeAll).toBeFocused();
  await page.keyboard.press('Escape');
  await expect(alpha).toBeFocused();

  // The pointer stays over Close All when the menu reopens.
  await page.keyboard.press('Shift+F10');
  await expect(close).toBeFocused();
  await page.keyboard.press('Enter');
  await expect(tabs).toHaveCount(1);
  await expect(tabs).toContainText('bravo.mbt');
});

test('Close All from the toolbar preserves the expanded launcher and the next tab', async ({ page }) => {
  const app = await openTabs(page, ['alpha', 'bravo']);
  await page.locator('.panel-expand').click();
  await page.locator('.tab-close-all').click();
  await expect(page.locator('.editor-tab')).toHaveCount(0);
  await expect(page.locator('.dock-launcher')).toBeVisible();
  const restore = page.locator('.panel-expand');
  await expect(restore).toHaveAttribute('aria-pressed', 'true');
  await app.openQuickOpen();
  await page.locator('#quick-open-input').fill('alpha');
  await page.getByRole('option', { name: /alpha\.mbt/ }).click();
  await expect(page.locator('.crumb-file')).toContainText('alpha.mbt');
  await expect(restore).toHaveAttribute('aria-pressed', 'true');
});

test('opening a tab menu by right-click or keyboard dismisses the plus launcher', async ({ page }) => {
  await openTabs(page, ['alpha']);
  const tab = page.locator('.editor-tab').first();
  for (const gesture of ['right-click', 'keyboard']) {
    await page.locator('#dock-new-tab').click();
    await expect(page.locator('#dock-new-tab-menu')).toBeVisible();
    if (gesture === 'right-click') await tab.click({ button: 'right' });
    else {
      await tab.focus();
      await page.keyboard.press('Shift+F10');
    }
    await expect(page.locator('#tab-actions-content')).toBeVisible();
    await expect(page.locator('#dock-new-tab-menu')).toBeHidden();
    await page.keyboard.press('Escape');
    await expect(page.locator('#tab-actions-content')).toBeHidden();
  }
  await page.locator('#dock-new-tab').click();
  await expect(page.locator('#dock-new-tab-menu')).toBeVisible();
});

test('open tab menu follows live locale changes', async ({ page }) => {
  await openTabs(page, ['alpha', 'bravo']);
  const tabs = page.locator('.editor-tab');
  await tabs.filter({ hasText: 'alpha.mbt' }).click({ button: 'right' });
  const menu = page.locator('#tab-actions-content');
  await expect(menu).toBeVisible();
  const original = await menu.getAttribute('aria-label');
  for (const locale of ['ja', 'en']) {
    await page.evaluate(locale => {
      Object.defineProperty(navigator, 'languages', { configurable: true, value: [locale] });
      window.dispatchEvent(new Event('languagechange'));
    }, locale);
    await expect(page.locator('html')).toHaveAttribute('lang', locale);
    await expect(menu).toBeVisible();
    await expect(menu).toHaveAccessibleName(/\S/);
    if (locale === 'ja') await expect(menu).not.toHaveAccessibleName(original);
    else await expect(menu).toHaveAccessibleName(original);
  }
  await menu.getByRole('menuitem', { name: 'Close', exact: true }).click();
  await expect(tabs).toHaveCount(1);
  await expect(tabs).toContainText('bravo.mbt');
});

// Exercise the real frontend visibility commands with a simulated Proton
// transport. This does not launch a native CEF window.
test('tab menu hides and restores the native browser view through the host bridge', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.installNative();
  await page.goto('/index.html');
  await app.openSession();
  await app.openReview();
  await page.locator('#dock-new-tab').click();
  await page.locator('#dock-new-tab-menu').getByRole('menuitem', { name: 'Browse', exact: true }).click();
  await page.locator('#browser-address-input').fill('https://example.com');
  await page.locator('#browser-address-input').press('Enter');
  const visible = () => app.requests.filter(r => r.method === 'browser.set_visible').at(-1)?.params.visible;
  await expect.poll(visible).toBe(true);
  const shows = () => app.requests.filter(r => r.method === 'browser.set_visible' && r.params.visible);
  const composer = page.locator('#task');
  await composer.fill('Keep this draft');
  // Native browser contents have a separate renderer. Model its focus return
  // at the window boundary, while leaving the real composer focused.
  for (let attempt = 0; attempt < 2; attempt++) {
    const before = shows().length;
    await page.evaluate(() => window.dispatchEvent(new Event('blur')));
    await page.evaluate(() => window.dispatchEvent(new Event('focus')));
    await expect.poll(() => shows().length).toBe(before + 1);
    await expect(composer).toBeFocused();
    await expect(composer).toHaveValue('Keep this draft');
  }
  // Switching between HTML controls does not refire the window focus event.
  await page.locator('#browser-address-input').focus();
  const beforeComposerFocus = shows().length;
  await composer.focus();
  await expect.poll(() => shows().length).toBeGreaterThan(beforeComposerFocus);
  await expect(composer).toBeFocused();
  await expect(composer).toHaveValue('Keep this draft');
  // Clicking a control that already has focus still raises CEF's main HWND.
  const beforeComposerClick = shows().length;
  await composer.click();
  await expect.poll(() => shows().length).toBeGreaterThan(beforeComposerClick);
  await expect(composer).toBeFocused();
  const tab = page.locator('[data-slot="context-menu-trigger"][id*=":browser:"]');
  const menu = page.locator('#tab-actions-content');
  for (const dismiss of ['escape', 'outside', 'resize', 'action']) {
    await tab.click({ button: 'right' });
    await expect(menu).toBeVisible();
    await expect.poll(visible).toBe(false);
    const before = shows().length;
    // Let the focus update render before checking the native bridge log.
    await page.evaluate(() => {
      window.dispatchEvent(new Event('focus'));
      return new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    });
    await expect(menu).toBeVisible();
    expect(shows()).toHaveLength(before);
    if (dismiss === 'escape') await page.keyboard.press('Escape');
    else if (dismiss === 'outside') await page.locator('#task').click();
    else if (dismiss === 'resize') await page.setViewportSize({ width: 1300, height: 900 });
    else await menu.getByRole('menuitem', { name: 'Close Others', exact: true }).click();
    await expect(menu).toBeHidden();
    await expect.poll(visible).toBe(true);
  }
});
