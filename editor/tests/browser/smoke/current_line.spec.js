import { expect, test } from '../support/test.js';
import { openWorkspaceFile } from '../support/app.js';

test('the current-line highlight follows the caret and remains aligned on blur', async ({ page }) => {
  await page.goto('/');
  await openWorkspaceFile(page, 'notes.txt');
  const editor = page.locator('.monaco-editor.readonly-editor');
  const highlight = editor.locator('.view-overlays .current-line');

  const toggle = page.locator('[data-action="toggle-theme"]');
  for (const theme of ['dark', 'light']) {
    const line = editor.locator('.view-line').nth(theme === 'dark' ? 0 : 2);
    if (theme === 'light') {
      await toggle.click();
    }
    await line.click({ position: { x: 8, y: 8 } });
    const expectAligned = () => expect.poll(async () => {
      const a = await highlight.boundingBox();
      const b = await line.boundingBox();
      return a !== null && b !== null && Math.abs(a.y - b.y) < 1;
    }).toBe(true);
    await expectAligned();
    await toggle.focus();
    await expect(toggle).toBeFocused();
    await expectAligned();
  }
});
