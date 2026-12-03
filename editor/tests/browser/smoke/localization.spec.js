import { expect, test } from '../support/test.js';

test('host language updates a mounted editor and its context menu', async ({ page }) => {
  await page.goto('/');
  await expect(page.locator('.editor-shell')).toHaveAttribute('data-status', 'ready');
  const editor = page.locator('section[aria-label]:has(.view-lines)').first();
  await expect(editor).toBeVisible();
  const initialLabel = await editor.getAttribute('aria-label');
  const source = await page.locator('.view-lines').first().innerText();
  const seenLabels = new Set([initialLabel]);
  for (let i = 0; i < 4; i++) {
    const prev = await editor.getAttribute('aria-label');
    await page.locator('[data-action="toggle-ui-language"]').click();
    await expect(editor).not.toHaveAttribute('aria-label', prev ?? '');
    const next = await editor.getAttribute('aria-label');
    expect(next).toBeTruthy();
    seenLabels.add(next);
    expect(await page.locator('.view-lines').first().innerText()).toBe(source);
    await page.locator('.view-line').first().click({ button: 'right' });
    await expect(page.getByRole('menu')).toBeVisible();
    await page.keyboard.press('Escape');
  }
  expect(seenLabels.size).toBe(5);
  await page.locator('[data-action="toggle-ui-language"]').click();
  await expect(editor).toHaveAttribute('aria-label', initialLabel ?? '');
});
