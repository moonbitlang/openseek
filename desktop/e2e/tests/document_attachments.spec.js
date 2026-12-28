import { test, expect } from './support/test.js';
import { readFileSync } from 'node:fs';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const pdf = {
  name: '下载-5-1.pdf', mimeType: 'application/pdf',
  buffer: readFileSync(new URL('../fixtures/office/two-pages.pdf', import.meta.url)),
};

async function open(page) {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await app.openSession();
  return app;
}

async function select(page, files = pdf) {
  const chooser = page.waitForEvent('filechooser');
  await page.locator('#composer-attach').click();
  await (await chooser).setFiles(files);
}

function imports(app) {
  return app.requests.filter(r => r.method === 'fs.import_attachment');
}

test('a failed batch retains the draft and retries only the remaining file', async ({ page }) => {
  const app = await open(page);
  const other = { name: 'notes.txt', mimeType: 'text/plain', buffer: Buffer.from('notes') };
  app.onRpc('fs.import_attachment', (_, next) => imports(app).length === 2
    ? { code: 'access_denied', error: 'Write failed' } : next());
  await page.locator('#task').fill('Compare these');
  await select(page, [pdf, other]);
  const chips = page.locator('.composer .mention-chip');
  await expect(chips).toHaveCount(2);
  await page.locator('#send').click();
  await expect.poll(() => imports(app).length).toBe(2);
  await expect(chips).toHaveCount(2);
  await expect(page.locator('#task')).toHaveValue('Compare these');
  expect(app.requests.some(r => r.method === 'agent.start')).toBe(false);
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(r => r.method === 'agent.start')?.params.task).toContain(other.name);
  expect(imports(app).map(r => r.params.source.name)).toEqual([pdf.name, other.name, other.name]);
  expect(app.requests.find(r => r.method === 'agent.start').params.task).toContain(pdf.name);
});

test('PDF preview and quotation stay in the draft until Send', async ({ page }) => {
  const app = await open(page);
  await page.locator('#task').fill('Explain this passage');
  await select(page);
  await expect(page.locator('#send')).toBeEnabled();
  const chip = page.locator('.mention-chip').filter({ hasText: pdf.name });
  await expect(chip).toBeVisible();
  await chip.locator('.mention-jump').click();
  await expect(page.locator('#openseek-office-surface')).toHaveAttribute('data-pdf-painted', 'true');
  const text = page.locator('.page[data-page-number="1"] [data-pdf-item]').filter({ hasText: 'OpenSeek PDF preview' }).first();
  await expect(text).toBeVisible();
  await text.evaluate(element => {
    const range = document.createRange();
    range.setStart(element.firstChild, 0);
    range.setEnd(element.firstChild, 8);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    document.dispatchEvent(new Event('selectionchange'));
  });
  const preview = page.locator('.office-selection-preview');
  await expect(preview).toBeVisible();
  await expect(preview).toHaveAttribute('title', /OpenSeek/);
  await expect(page.locator('.mention-chip')).toHaveCount(1);
  await preview.locator('textarea').fill('Explain the selected passage');
  await preview.getByRole('checkbox').check();
  await preview.getByRole('button', { name: 'Add feedback', exact: true }).click();
  await expect(preview).toBeHidden();
  await expect(page.locator('.mention-chip')).toHaveCount(2);
  await expect(page.locator('.mention-chip').filter({ hasText: 'Explain the selected passage' })).toBeVisible();
  expect(app.requests.some(r => r.method === 'agent.start')).toBe(false);
  expect(imports(app)).toHaveLength(0);
  await page.locator('#send').click();
  await expect.poll(() => imports(app).length).toBe(1);
  expect(imports(app)[0].params.source.data_base64).toBe(pdf.buffer.toString('base64'));
  await expect.poll(() => app.requests.find(r => r.method === 'agent.start')?.params.task).toContain('<office_selection>');
  const request = app.requests.find(r => r.method === 'agent.start');
  const quotation = JSON.parse(request.params.task.match(/<office_selection>([\s\S]*?)<\/office_selection>/)[1]);
  expect(quotation.source.reference.file).toBe('/workspace/.openseek/attachments/upload-1/下载-5-1.pdf');
  expect(quotation.selection.text).toBe('OpenSeek');
  expect(quotation.comment).toBe('Explain the selected passage');
  expect(request.params.images).toEqual([]);
  expect(app.requests.find(r => r.method === 'fs.stage_attachments').params.paths).toEqual([
    '.openseek/attachments/upload-1/下载-5-1.pdf',
  ]);
});

test('Markdown, DOCX, XLSX and PPTX drops with empty MIME types import as file links and preview original files', async ({ page }) => {
  const app = await open(page);
  const documents = [
    { name: 'notes.md', bytes: Buffer.from('# Imported Markdown\n\nUnified file link.').toString('base64') },
    { name: 'Report.DOCX', bytes: app.officeFiles['docs/report.docx'].data_base64 },
    { name: 'table.xlsx', bytes: app.officeFiles['docs/book1.xlsx'].data_base64 },
    { name: 'slides.PPTX', bytes: readFileSync(new URL('../fixtures/office/static-slides.pptx', import.meta.url)).toString('base64') },
  ];
  const prevented = await page.locator('#task').evaluate((target, documents) => {
    const transfer = new DataTransfer();
    for (const document of documents) {
      transfer.items.add(new File([Uint8Array.from(atob(document.bytes), c => c.charCodeAt(0))], document.name));
    }
    const event = new DragEvent('drop', { dataTransfer: transfer, bubbles: true, cancelable: true });
    target.dispatchEvent(event);
    return event.defaultPrevented;
  }, documents);
  expect(prevented).toBe(true);
  await expect(page.locator('.mention-chip')).toHaveCount(4);
  await page.locator('.mention-chip').filter({ hasText: 'notes.md' }).locator('.mention-jump').click();
  await expect(page.locator('#markdown-viewer-host')).toContainText('Imported Markdown');
  await page.locator('.mention-chip').filter({ hasText: 'Report.DOCX' }).locator('.mention-jump').click();
  await expect(page.locator('.word-page')).toContainText('Walking on imported air');
  await page.evaluate(() => { window.testOfficeRoot = document.getElementById('openseek-office-surface'); });
  await page.locator('.mention-chip').filter({ hasText: 'table.xlsx' }).locator('.mention-jump').click();
  await expect(page.locator('.sheet-document table').first()).toBeVisible();
  await page.locator('.mention-chip').filter({ hasText: 'slides.PPTX' }).locator('.mention-jump').click();
  await expect(page.locator('.pptx-slide')).toHaveCount(2);
  await expect(page.locator('.pptx-slide').first()).toContainText('PPTX preview');
  expect(await page.evaluate(() => window.testOfficeRoot === document.getElementById('openseek-office-surface'))).toBe(true);
  expect(imports(app)).toHaveLength(0);
  await page.locator('#send').click();
  await expect.poll(() => imports(app).length).toBe(documents.length);
  for (const document of documents) {
    expect(imports(app).find(r => r.params.source.name === document.name).params.source.data_base64).toBe(document.bytes);
  }
});
