import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('dialogs remain reachable in narrow and native titlebars', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install(); await app.goto();
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  const dialog = page.getByRole('dialog', { name: 'Settings', exact: true });
  await expect(dialog).toBeVisible();
  const general = dialog.getByRole('tab', { name: 'General', exact: true });
  const runtime = dialog.getByRole('tabpanel', { name: 'Engine', exact: true });
  for (const width of [1440, 390]) {
    await page.setViewportSize({ width, height: 844 });
    await expect(dialog.getByRole('tablist')).toHaveAttribute('aria-orientation', width === 390 ? 'horizontal' : 'vertical');
    await general.click();
    const next = width === 390 ? 'ArrowRight' : 'ArrowDown';
    await general.press(next);
    const appearance = dialog.getByRole('tab', { name: 'Appearance', exact: true });
    await expect(appearance).toBeFocused();
    await expect(appearance).toHaveAttribute('aria-selected', 'true');
    await appearance.press(next);
    const engine = dialog.getByRole('tab', { name: 'Engine', exact: true });
    await expect(engine).toBeFocused();
    await expect(engine).toHaveAttribute('aria-selected', 'true');
    await engine.press(width === 390 ? 'ArrowLeft' : 'ArrowUp');
    await expect(appearance).toBeFocused();
    await expect(appearance).toHaveAttribute('aria-selected', 'true');
    await appearance.press(next);
    await expect(runtime).toBeVisible();
    const key = runtime.getByLabel('API key', { exact: true });
    await key.fill('unfinished-settings-key');
    await general.click();
    await expect(runtime).not.toBeVisible();
    await dialog.getByRole('tab', { name: 'Engine', exact: true }).click();
    await expect(key).toHaveValue('unfinished-settings-key');
    await expect(dialog.getByRole('button', { name: 'Dismiss', exact: true })).toBeInViewport();
    expect(await dialog.evaluate(node => node.scrollWidth <= node.clientWidth)).toBe(true);
    expect(await runtime.evaluate(node => node.scrollWidth <= node.clientWidth)).toBe(true);
    await runtime.evaluate(node => { node.scrollTop = node.scrollHeight; });
    await expect(dialog.getByRole('tablist')).toBeInViewport();
  }
  await dialog.getByRole('button', { name: 'Dismiss', exact: true }).click();
  await page.setViewportSize({ width: 1440, height: 844 });
  await page.evaluate(() => {
    document.documentElement.style.setProperty('--native-titlebar-left', '84px');
    document.documentElement.style.setProperty('--native-titlebar-height', '28px');
    document.querySelector('.app').style.setProperty('--sidebar-width', '220px');
  });
  const toggle = page.getByRole('button', { name: /^(Hide|Show) sidebar$/ });
  await expect(toggle).toBeInViewport();
  await toggle.click();
  await expect(toggle).toHaveAccessibleName('Show sidebar');
  await toggle.click();
  await expect(toggle).toHaveAccessibleName('Hide sidebar');
  await expect(page.locator('.sidebar-mode')).toBeInViewport();
});
