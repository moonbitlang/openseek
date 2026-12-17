import { test, expect } from './support/test.js';
import { readFileSync } from 'node:fs';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function openWorkbook(page) {
  const app = new DesktopBrowserHarness(page);
  app.officeFiles['docs/clipboard.xlsx'] = {
    data_base64: readFileSync(new URL('../fixtures/office/clipboard.xlsx', import.meta.url)).toString('base64'),
    media_type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    sig: 'office:clipboard',
  };
  app.directoryEntries['/workspace'] = [{ name: 'docs', is_dir: true }];
  app.directoryEntries['/workspace/docs'] = [{ name: 'clipboard.xlsx', is_dir: false }];
  app.searchFiles = ['docs/clipboard.xlsx'];
  await app.install();
  await app.goto();
  await app.openSession();
  await page.getByRole('button', { name: 'Hide sidebar', exact: true }).click();
  await app.openReview({ waitForHistory: false });
  await page.getByRole('tab', { name: 'Files', exact: true }).click();
  await app.openQuickOpen();
  await page.locator('#quick-open-input').fill('clipboard.xlsx');
  await page.getByRole('option', { name: /clipboard\.xlsx/ }).click();
  await expect(page.locator('section[data-sheet="Clipboard"]')).toBeVisible();
}

async function selectRange(page, start, end, sheet = 'Clipboard') {
  const section = page.locator(`section[data-sheet="${sheet}"]`);
  const first = await section.locator(`td[data-cell="${start}"]`).boundingBox();
  const last = await section.locator(`td[data-cell="${end}"]`).boundingBox();
  await page.mouse.move(first.x + first.width / 2, first.y + first.height / 2);
  await page.mouse.down();
  await page.mouse.move(last.x + last.width / 2, last.y + last.height / 2);
  await page.mouse.up();
}

test('Excel copies TSV, Markdown, and merged cells and retries clipboard failures', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await openWorkbook(page);
  await expect(page.locator('.excel-copy-controls')).toHaveCount(0);
  await selectRange(page, 'A1', 'C2');
  await page.getByRole('button', { name: 'Copy table', exact: true }).click();
  const feedback = page.locator('.excel-copy-controls').getByRole('status');
  await expect(feedback).not.toBeEmpty();
  const copied = await feedback.innerText();
  const tsv = '商品\t说明\t金额\r\n月光杯 🌙\t"管道|反斜\\\n""引号""\t<文字>"\t123';
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText()).then(text => text.replaceAll('\r\n', '\n')))
    .toBe(tsv.replaceAll('\r\n', '\n'));
  await page.getByRole('button', { name: 'Copy as Markdown table', exact: true }).click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText()).then(text => text.replaceAll('\r\n', '\n')))
    .toBe('| 商品 | 说明 | 金额 |\n| --- | --- | --- |\n| 月光杯 🌙 | 管道\\|反斜\\\\<br>"引号"\t&lt;文字&gt; | 123 |');
  await expect(page.locator('.mention-chip')).toHaveCount(0);
  await expect(page.locator('.office-selection-preview textarea')).toHaveValue('');

  // Switching sheets clears the active selection controls.
  await page.getByRole('tab', { name: 'Long', exact: true }).click();
  await expect(page.locator('.excel-copy-controls')).toHaveCount(0);
  await page.getByRole('tab', { name: 'Clipboard', exact: true }).click();

  // Merged coverage and a trailing empty row survive TSV copy and clear on Escape.
  await selectRange(page, 'A3', 'C4');
  const copyButton = page.getByRole('button', { name: 'Copy table', exact: true });
  await copyButton.click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText()).then(text => text.replaceAll('\r\n', '\n')))
    .toBe('合并\t\tEND\n\t\t');
  // Clipboard bytes can be visible before the asynchronous completion enables the button.
  await expect(copyButton).toBeEnabled();
  await copyButton.press('Escape');
  await expect(page.locator('.excel-copy-controls')).toHaveCount(0);
  await expect(page.locator('.office-cell-selected')).toHaveCount(0);

  // Clipboard failure reports an error and can retry.
  await page.evaluate(() => {
    window.failExcelCopy = true;
    window.excelCopies = [];
    Object.defineProperty(navigator.clipboard, 'writeText', {
      configurable: true,
      value: text => {
        if (window.failExcelCopy) return Promise.reject(new Error('denied'));
        window.excelCopies.push(text);
        return Promise.resolve();
      },
    });
  });
  await selectRange(page, 'A1', 'A1');
  await copyButton.click();
  await expect(feedback).not.toBeEmpty();
  await expect(feedback).not.toHaveText(copied);
  await expect(copyButton).toBeEnabled();
  await page.evaluate(() => { window.failExcelCopy = false; });
  await copyButton.click();
  await expect(feedback).toHaveText(copied);
  expect(await page.evaluate(() => window.excelCopies)).toEqual(['商品']);
});
