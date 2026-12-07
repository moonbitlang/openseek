import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('the overview and conversation remain usable at wide and narrow widths', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.gitBranch = { branch: 'feature/overview-layout' };
  await page.setViewportSize({ width: 1440, height: 900 });
  await app.install();
  await app.goto();
  await app.openSession();
  await page.getByRole('button', { name: 'Show overview', exact: true }).click();
  const panel = page.getByRole('complementary', { name: 'Overview' });
  await expect(panel).toBeVisible();
  await expect(panel.getByRole('button', { name: 'Changes', exact: true })).toBeVisible();

  const message = page.locator('.transcript .msg-content', { hasText: 'Show the browser fixture' });
  await expect(message).toBeVisible();
  // Lengthen the transcript to verify that using the wheel below the overview scrolls it.
  const scroller = page.locator('.transcript');
  await scroller.evaluate((el) => {
    el.querySelector('.stream').style.paddingBottom = '2000px';
    el.scrollTop = el.scrollHeight;
  });
  const bottom = await scroller.evaluate((el) => el.scrollTop);
  expect(bottom).toBeGreaterThan(0);
  const rail = await panel.boundingBox();
  const transcript = await scroller.boundingBox();
  const below = transcript.y + transcript.height - 30;
  expect(below).toBeGreaterThan(rail.y + rail.height);
  await page.mouse.move(rail.x + rail.width / 2, below);
  await page.mouse.wheel(0, -200);
  await expect.poll(() => scroller.evaluate((el) => el.scrollTop)).toBeLessThan(bottom);
  await scroller.evaluate((el) => { el.scrollTop = 0; });
  await scroller.evaluate((el) => { el.querySelector('.stream').style.paddingBottom = ''; });

  // Cards taller than the pane scroll inside the overview.
  const first = panel.locator('.conv-overview-card').first();
  await first.evaluate((el) => { el.style.minHeight = '2000px'; });
  const tall = await panel.boundingBox();
  expect(await panel.evaluate((el) => el.scrollHeight > el.clientHeight)).toBe(true);
  const firstBox = await first.boundingBox();
  const panelTop = { x: tall.x + tall.width / 2, y: (tall.y + firstBox.y) / 2 };
  expect(await panel.evaluate((el, { x, y }) => el.contains(document.elementFromPoint(x, y)), panelTop)).toBe(true);
  await page.mouse.move(tall.x + tall.width / 2, tall.y + tall.height / 2);
  await page.mouse.wheel(0, 200);
  await expect.poll(() => panel.evaluate((el) => el.scrollTop)).toBeGreaterThan(0);
  await first.evaluate((el) => { el.style.minHeight = ''; });

  // The composer stays usable with the overview open at a narrow width.
  await page.setViewportSize({ width: 960, height: 900 });
  await expect(panel).toBeVisible();
  await expect(message).toBeVisible();
  await page.getByRole('textbox').first().click();
  await expect(page.getByRole('textbox').first()).toBeFocused();

  // The overview's controls remain reachable at phone widths.
  for (const width of [760, 390]) {
    await page.setViewportSize({ width, height: 800 });
    await expect(panel).toBeVisible();
    await expect(message).toBeVisible();
    await panel.getByRole('button', { name: 'Changes', exact: true }).click({ trial: true });
  }
  await page.getByRole('button', { name: 'Hide overview', exact: true }).click();
  await expect(panel).toBeHidden();
  await page.getByRole('button', { name: 'Show overview', exact: true }).click();
  await expect(panel).toBeVisible();
});
