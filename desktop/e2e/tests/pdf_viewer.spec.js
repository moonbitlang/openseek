import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { pinchZoom } from './support/office_zoom.js';

async function annotateSelection(preview) {
  await expect(preview.locator('textarea')).toBeVisible();
  await expect(preview).not.toHaveAttribute('title', '');
  const source = await preview.getAttribute('title');
  await preview.locator('textarea').fill(source.slice(source.indexOf('\n') + 1).trim() || 'Inspect selected cells');
  await preview.getByRole('checkbox').check();
  await preview.locator('textarea').press('Enter');
}

async function openFile(app, name) {
  await app.openQuickOpen();
  await app.page.locator('#quick-open-input').fill(name);
  await app.page.getByRole('option', { name: new RegExp(name.replaceAll('.', '\\.')) }).click();
}

async function setup(page, sessions = []) {
  const app = new DesktopBrowserHarness(page);
  app.liveSessions.push(...sessions);
  app.officeFiles['docs/broken.pdf'] = {
    data_base64: Buffer.from('invalid PDF data').toString('base64'),
    media_type: 'application/pdf', sig: 'pdf:broken',
  };
  app.searchFiles = ['docs/report.pdf', 'docs/encrypted.pdf', 'docs/broken.pdf', 'docs/report.docx'];
  app.directoryEntries['/workspace'] = [{ name: 'docs', is_dir: true }];
  app.directoryEntries['/workspace/docs'] = app.searchFiles.map(path => ({ name: path.split('/').at(-1), is_dir: false }));
  await app.install();
  await app.goto();
  await app.openSession();
  return app;
}

async function expectPdf(page) {
  await expect(page.locator('#openseek-office-surface')).toHaveAttribute('data-pdf-painted', 'true');
  await expect(page.locator('.pdfViewer .page')).toHaveCount(2);
  await expect(page.locator('.pdf-viewer-toolbar').getByRole('spinbutton')).toBeEnabled();
  await expect(page.locator('.viewer-notice')).toBeHidden();
  await expect(page.locator('#pdf-password-dialog')).toBeHidden();
}

test('PDF search reaches a later page without native stream iteration', async ({ page }) => {
  // WKWebView can paint the pages even when PDF.js cannot index their text.
  await page.addInitScript(() => {
    delete ReadableStream.prototype[Symbol.asyncIterator];
    delete ReadableStream.prototype.values;
  });
  const app = await setup(page);
  await openFile(app, 'report.pdf');
  await expectPdf(page);
  await page.locator('.office-viewer-toolbar').getByRole('searchbox').fill('Second');
  await expect(page.locator('.pdf-viewer-toolbar').getByRole('spinbutton')).toHaveValue('2');
  await expect(page.locator('.textLayer .highlight').first()).toHaveText('Second');
});

test('PDF controls and confirmed text selections retain structured context', async ({ page }) => {
  await page.clock.install();
  const app = await setup(page);
  await openFile(app, 'report.pdf');
  await expectPdf(page);
  await expect(page.locator('.textLayer').first()).toContainText('OpenSeek PDF preview');
  await expect(page.locator('.pdfViewer canvas').first()).toBeVisible();
  const pageWidth = () => page.locator('[data-page-number="1"]').first().evaluate(node => node.getBoundingClientRect().width);
  const beforeZoom = await pageWidth();
  await page.getByRole('button', { name: 'Zoom in', exact: true }).click();
  await expect.poll(pageWidth).toBeGreaterThan(beforeZoom);
  await page.getByRole('button', { name: 'Fit page width', exact: true }).click();
  await expect.poll(() => page.locator('#openseek-office-surface').evaluate(host => host.__officeViewerPdf.viewer.currentScaleValue))
    .toBe('page-width');
  await page.getByRole('button', { name: 'Rotate clockwise', exact: true }).click();
  await expect.poll(() => page.locator('#openseek-office-surface').evaluate(host => host.__officeViewerPdf.viewer.pagesRotation)).toBe(90);
  await page.locator('.office-viewer-toolbar').getByRole('searchbox').fill('Second');
  await expect(page.locator('.pdf-search-count')).toHaveText(/\b1\D+1\b/);
  await expect(page.locator('.pdf-viewer-toolbar').getByRole('spinbutton')).toHaveValue('2');
  await page.locator('.office-viewer-toolbar').getByRole('searchbox').fill('');
  // PDF.js removes match highlights asynchronously; until then the item's
  // text is split around a highlight span and has no single text node.
  await expect(page.locator('.textLayer .highlight')).toHaveCount(0);
  const second = page.locator('.page[data-page-number="2"] [data-pdf-item]').filter({ hasText: 'Second page selection' }).first();
  await expect(second).toBeVisible();
  await pinchZoom(page, second);
  await expect(second).toBeVisible();
  const selectSecond = async (end = 6) => second.evaluate((element, end) => {
    const range = document.createRange();
    range.setStart(element.firstChild, 0);
    range.setEnd(element.firstChild, end);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    document.dispatchEvent(new Event('selectionchange'));
  }, end);
  const preview = page.locator('#office-feedback-input');
  await second.dispatchEvent('pointerdown', { button: 0, isPrimary: true, pointerId: 7 });
  await selectSecond();
  // Advance pending selection work during a held drag, without sleeping.
  await expect.poll(() => page.evaluate(() => getSelection().toString())).toBe('Second');
  await page.clock.runFor(500);
  await expect(preview).toBeHidden();
  await second.dispatchEvent('pointerup', { button: 0, isPrimary: true, pointerId: 7 });
  await expect(preview).toBeVisible();
  await expect(preview).toHaveAttribute('title', /report\.pdf.*\b2\b/);
  await expect.poll(() => preview.getAttribute('title')).toContain('Second');
  await expect(page.locator('.mention-chip')).toHaveCount(0);
  await preview.locator('textarea').press('Escape');
  await expect(preview).toBeHidden();
  await expect(page.locator('.mention-chip')).toHaveCount(0);
  await selectSecond();
  await expect(preview).toBeVisible();
  await annotateSelection(preview);
  await expect(preview).toBeHidden();
  await expect(page.locator('.mention-chip')).toContainText(/report\.pdf.*\b2\b/);
  await expect(page.locator('.mention-chip')).toContainText('Second');
  await selectSecond(11);
  await expect.poll(() => preview.getAttribute('title')).toContain('Second page');
  await expect(page.locator('.mention-chip')).toHaveCount(1);
  await annotateSelection(preview);
  await expect(page.locator('.mention-chip')).toHaveCount(2);
  await page.locator('#task').fill('Explain this PDF passage');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(request => request.method === 'agent.start')?.params.task).toContain('<office_selection>');
  const task = app.requests.find(request => request.method === 'agent.start').params.task;
  const selection = JSON.parse(task.match(/<office_selection>([\s\S]*?)<\/office_selection>/)[1]);
  expect(selection.schema).toBe('office.selection.materialized.v1');
  expect(selection.selection.text).toBe('Second');
  expect(selection.source.readable).toBe(true);
  expect(selection.source.reference.schema).toBe('office.pdf.text-range.v1');
  expect(selection.source.reference.file).toBe('/workspace/docs/report.pdf');
  expect(selection.source.reference.start.page).toBe(2);
  expect(selection.source.reference.end.offset_utf16).toBe(6);
  expect(selection.source.reference.document.sha256).toMatch(/^[0-9a-f]{64}$/);
  expect(task).toContain('Explain this PDF passage');
  expect([...task.matchAll(/<office_selection>([\s\S]*?)<\/office_selection>/g)]).toHaveLength(2);
});

test('malformed and encrypted PDFs report failure, retry passwords, and release cancelled sessions', async ({ page }) => {
  const app = await setup(page);
  await openFile(app, 'broken.pdf');
  await expect(page.locator('.viewer-notice')).toBeVisible();
  await expect(page.locator('.viewer-notice')).toContainText(/\S/);
  await expect(page.locator('.viewer-notice')).not.toContainText(/Invalid PDF|base64|Error:|stack/i);

  const dialog = page.locator('#pdf-password-dialog');
  const input = dialog.locator('input[type="password"]');
  const unlock = dialog.locator('button[type="submit"]');
  await expect(input).not.toBeAttached();
  await openFile(app, 'encrypted.pdf');
  await expect(dialog).toBeVisible();
  await expect(dialog.getByRole('alert')).toBeHidden();
  // Chromium autofill can emit a bubbling keydown with no KeyboardEvent data.
  await input.evaluate(field => field.dispatchEvent(new Event('keydown', { bubbles: true })));
  await input.fill('incorrect');
  await unlock.click();
  await expect(dialog.getByRole('alert')).not.toBeEmpty();
  await expect(dialog.getByRole('alert')).toBeVisible();
  await expect(input).toHaveValue('');
  await input.fill('open-seek');
  await unlock.click();
  await expectPdf(page);
  await expect(input).not.toBeAttached();
  await openFile(app, 'report.docx');
  await openFile(app, 'encrypted.pdf');
  await expect(dialog).toBeVisible();
  await page.locator('#openseek-office-surface').evaluate(host => { window.cancelledPdf = host.__officeViewerPdf; });
  await dialog.locator('form button[type="button"]').click();
  await expect(dialog).toBeHidden();
  await expect(input).not.toBeAttached();
  await expect(page.locator('.viewer-notice')).toBeVisible();
  await expect(page.locator('.viewer-notice')).not.toBeEmpty();
  expect(await page.evaluate(() => window.cancelledPdf.alive)).toBe(false);
  await openFile(app, 'report.pdf');
  await expectPdf(page);
  await expect(page.locator('.textLayer').first()).toContainText('OpenSeek PDF preview');
});

async function captureRegion(page, rect, { confirm = true } = {}) {
  await page.locator('.pdf-capture-button').click();
  await expect(page.locator('.pdf-region-capture')).toBeVisible();
  const a = { x: rect.x, y: rect.y }, b = { x: rect.x + rect.width, y: rect.y + rect.height };
  await page.mouse.move(...Object.values(a));
  await page.mouse.down();
  await page.mouse.move(...Object.values(b), { steps: 8 });
  await page.mouse.up();
  await expect(page.locator('.pdf-region-capture')).toHaveCount(0);
  if (confirm && rect.width >= 4 && rect.height >= 4) {
    const feedback = page.locator('.pdf-capture-feedback');
    await expect(feedback.locator('textarea')).toBeVisible();
    await feedback.getByRole('checkbox').check();
    await feedback.locator('.agent-feedback-input-action').click();
    await expect(feedback).toBeHidden();
  }
}

test.describe('PDF region screenshots', () => {
  test.use({ deviceScaleFactor: 2 });

  test('crops real page pixels at display resolution and sends an image without losing typed text', async ({ page }) => {
    const app = await setup(page);
    await openFile(app, 'report.pdf');
    await expectPdf(page);
    await page.locator('#task').fill('Explain this figure');
    const source = page.locator('.pdfViewer canvas').first();
    const bounds = await source.boundingBox();
    const rect = { x: Math.ceil(bounds.x + 30), y: Math.ceil(bounds.y + 25), width: 250, height: 120 };
    // An independently cropped page bitmap is the expected attachment, including DPI.
    const expected = await source.evaluate((canvas, rect) => {
      const b = canvas.getBoundingClientRect(), scale = canvas.width / b.width;
      const image = document.createElement('canvas');
      image.width = Math.ceil(rect.width * scale); image.height = Math.ceil(rect.height * scale);
      image.getContext('2d').drawImage(canvas, (rect.x-b.left)*scale, (rect.y-b.top)*scale,
        rect.width*scale, rect.height*scale, 0, 0, rect.width*scale, rect.height*scale);
      return { url: image.toDataURL(), width: image.width, height: image.height };
    }, rect);
    await captureRegion(page, rect);
    const attachment = page.locator('.composer-image img');
    await expect(attachment).toHaveAttribute('src', expected.url);
    expect(await attachment.evaluate(img => [img.naturalWidth, img.naturalHeight])).toEqual([expected.width, expected.height]);
    expect(expected.width).toBeGreaterThan(rect.width);
    await expect(page.locator('#task')).toHaveValue('Explain this figure');
    expect(app.requests.filter(r => r.method === 'agent.start')).toHaveLength(0);
    await page.locator('#send').click();
    await expect.poll(() => app.requests.filter(r => r.method === 'agent.start').length).toBe(1);
    const request = app.requests.find(r => r.method === 'agent.start');
    expect(JSON.stringify(request.params)).toContain(expected.url);
    expect(JSON.stringify(request.params)).toContain('Explain this figure');
    await expect(page.locator('.composer-image')).toHaveCount(0);
  });
});

test.describe('PDF touch capture', () => {
  test.use({ hasTouch: true });

  test('PDF touch drags capture a region and restore panning afterward', async ({ page }) => {
    const app = await setup(page);
    await openFile(app, 'report.pdf');
    await expectPdf(page);
    const container = page.locator('.pdf-container');
    const before = await container.evaluate(el => el.scrollTop);
    const bounds = await page.locator('.pdfViewer canvas').first().boundingBox();
    const cdp = await page.context().newCDPSession(page);
    const drag = async () => {
      const x = Math.ceil(bounds.x + 100), y = Math.ceil(bounds.y + 250);
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
      for (let step = 1; step <= 8; step++) {
        await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x: x + step * 10, y: y - step * 15 }] });
      }
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
    };
    const button = page.locator('.pdf-capture-button');
    await button.click();
    await expect(page.locator('.pdf-region-capture')).toBeVisible();
    await drag();
    const input = page.locator('.pdf-capture-feedback textarea');
    await expect(input).toBeVisible();
    expect(await container.evaluate(el => el.scrollTop)).toBe(before);
    const capture = page.locator('.pdf-region-capture');
    await expect(capture).toBeHidden();
    await input.press('Escape');
    await button.click();
    await expect(capture).toBeVisible();
    await page.keyboard.press('Escape');
    await expect(capture).toBeHidden();
    await drag();
    await expect.poll(() => container.evaluate(el => el.scrollTop)).toBeGreaterThan(before);
    await cdp.detach();
  });
});

test('PDF capture feedback sends the image and instruction with existing typing', async ({ page }) => {
    const app = await setup(page);
    await openFile(app, 'report.pdf');
    await expectPdf(page);
    await page.locator('#task').fill('Keep my existing draft');
    const b = await page.locator('.pdfViewer canvas').first().boundingBox();
    await captureRegion(page, { x: Math.ceil(b.x + 35), y: Math.ceil(b.y + 30), width: 240, height: 120 }, { confirm: false });
    const feedback = page.locator('.pdf-capture-feedback');
    const input = feedback.locator('textarea');
    await expect(input).toBeVisible();
    await input.fill('把这部分改成中文，并加上标题');
    // Scrolling hides an offscreen anchor without discarding the comment.
    const scroll = page.locator('.pdf-container');
    const before = await scroll.evaluate(el => el.scrollTop);
    await scroll.evaluate(el => { el.scrollTop += 400; });
    await expect(input).toBeHidden();
    await scroll.evaluate((el, top) => { el.scrollTop = top; }, before);
    await expect(input).toHaveValue('把这部分改成中文，并加上标题');
    await expect(input).toBeVisible();
    await input.press('Alt+Enter');
    const method = 'agent.start';
    await expect.poll(() => app.requests.filter(r => r.method === method).length).toBe(1);
    const request = JSON.stringify(app.requests.find(r => r.method === method).params);
    expect(request).toContain('data:image/png;base64,');
    expect(request).toContain('Keep my existing draft');
    expect(request).toContain('把这部分改成中文，并加上标题');
    const params = app.requests.find(r => r.method === method).params;
    const prompt = params.task;
    const selections = [...prompt.matchAll(/<office_selection>([\s\S]*?)<\/office_selection>/g)].map(match => JSON.parse(match[1]));
    expect(selections).toHaveLength(1);
    const selection = selections[0];
    expect(selection.schema).toBe('office.selection.materialized.v1');
    expect(selection.comment).toBe('把这部分改成中文，并加上标题');
    expect(selection.selection).toEqual({ format: 'pdf', kind: 'pdf-region', pages: [1] });
    expect(selection.source.file).toBe('/workspace/docs/report.pdf');
    expect(selection.source.capture.document.sha256).toMatch(/^[0-9a-f]{64}$/);
    expect(selection.source.capture.regions).toHaveLength(1);
    const { page: number, geometry } = selection.source.capture.regions[0];
    expect(number).toBe(1);
    expect(geometry.space).toBe('pdf-page-user-space');
    expect(geometry.bbox).toHaveLength(4);
    expect(geometry.bbox.every(Number.isFinite)).toBe(true);
    expect(geometry.bbox[2]).toBeGreaterThan(geometry.bbox[0]);
    expect(geometry.bbox[3]).toBeGreaterThan(geometry.bbox[1]);
    await expect(feedback).toBeHidden();
  });

async function hoverPdfText(page, text) {
  const span = page.locator('.textLayer span[data-pdf-item]').filter({ hasText: text }).first();
  await expect(span).toBeVisible();
  await span.hover();
  const b = await span.boundingBox();
  await expect(page.locator('.pdf-region-capture-box')).toBeVisible();
  return b;
}

test('PDF element hover and a slightly moving click attach text, page and screenshot', async ({ page }) => {
  const app = await setup(page);
  await openFile(app, 'report.pdf');
  await expectPdf(page);
  await page.locator('.pdf-capture-button').click();
  const b = await hoverPdfText(page, 'OpenSeek PDF preview');
  await page.mouse.down();
  await page.mouse.move(b.x + b.width / 2 + 2, b.y + b.height / 2 + 1);
  await page.mouse.up();
  const feedback = page.locator('.pdf-capture-feedback');
  await expect(feedback.locator('textarea')).toBeVisible();
  await feedback.locator('textarea').fill('Rename this heading');
  await feedback.getByRole('checkbox').check();
  await feedback.locator('textarea').press('Enter');
  await expect(page.locator('#task')).toHaveValue('');
  await expect(page.locator('.mention-chip')).toContainText(/report\.pdf.*\b1\b/);
  await expect(page.locator('.mention-chip [title]').first()).toHaveAttribute('title', /OpenSeek PDF preview[\s\S]*Rename this heading/);
  await page.locator('#send').click();
  await expect.poll(() => app.requests.filter(r => r.method === 'agent.start').length).toBe(1);
  const params = app.requests.find(r => r.method === 'agent.start').params;
  const selection = JSON.parse(params.task.match(/<office_selection>([\s\S]*?)<\/office_selection>/)[1]);
  expect(selection.selection.text).toBe('OpenSeek PDF preview');
  expect(selection.comment).toBe('Rename this heading');
  expect(selection.source.file).toBe('/workspace/docs/report.pdf');
  expect(JSON.stringify(params)).toContain('data:image/png;base64,');
  const event = {
    sequence: app.sessionEvents.at(-1).sequence + 1,
    item: {
      kind: 'user',
      payload: {
        content: params.task,
        submission_id: params.submission_id,
      },
    },
  };
  app.sessionEvents.push(event);
  app.notify('session.event', {
    session: 'session-1', session_root: '/workspace/.openseek', sequence: event.sequence, event,
  });
  const sent = page.locator('.msg.user').last();
  const expectSent = async () => {
    await expect(sent.locator('.mention-chip')).toContainText(/report\.pdf.*\b1\b/);
    await expect(sent.locator('.msg-content')).toHaveText('Rename this heading');
  };
  await expectSent();
  await page.reload();
  await app.openSession();
  await expectSent();
});

test('PDF in-place text edit mode edits text across IME composition, preserves page on reload, and cancels on Escape', async ({ page }) => {
  const app = await setup(page);
  const preview = Promise.withResolvers();
  app.onRpc('fs.preview_pdf_text', async (request, next) => {
    if (request.params.segments[0] === 'Earlier') await preview.promise;
    return next();
  });
  await openFile(app, 'report.pdf');
  await expectPdf(page);

  await page.getByRole('spinbutton').fill('2');
  await page.getByRole('spinbutton').press('Enter');
  await expect(page.getByRole('spinbutton')).toHaveValue('2');

  const editToggle = page.getByTestId('pdf-edit-toggle');
  await editToggle.click();
  await expect(editToggle).toHaveAttribute('aria-pressed', 'true');

  const lineBox = page.getByTitle('Second page selection', { exact: true });
  await expect(lineBox).toBeVisible();
  await lineBox.click();

  const inlineInput = page.locator('[data-pdf-edit-input]');
  await expect(inlineInput).toBeVisible();
  await expect(inlineInput).toHaveValue('Second page selection');

  // Escape cancels without calling fs.edit_pdf_text
  try {
    await inlineInput.fill('Earlier');
    await expect.poll(() => app.requests.some(r => r.method === 'fs.preview_pdf_text')).toBe(true);
    await inlineInput.fill('Discarded draft with a longer line');
  } finally {
    preview.resolve();
  }
  // End follows the draft PDF's last insertion point.
  await expect(async () => {
    await inlineInput.press('Home');
    await inlineInput.press('End');
    expect(await inlineInput.evaluate(el => el.selectionStart)).toBe('Discarded draft with a longer line'.length);
  }).toPass({ timeout: 5000 });
  await inlineInput.press('Escape');
  await expect(inlineInput).toHaveCount(0);
  expect(app.requests.filter(r => r.method === 'fs.edit_pdf_text')).toHaveLength(0);

  // Re-open inline editor, verify IME Enter during composition does not prematurely commit, then commit
  await lineBox.click();
  await expect(inlineInput).toBeVisible();
  await inlineInput.evaluate(el => {
    el.value = 'Second page updated';
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new CompositionEvent('compositionstart', { bubbles: true }));
    el.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', isComposing: true, bubbles: true, cancelable: true }));
  });
  expect(app.requests.filter(r => r.method === 'fs.edit_pdf_text')).toHaveLength(0);

  await inlineInput.evaluate(el => {
    el.dispatchEvent(new CompositionEvent('compositionend', { bubbles: true }));
  });
  await inlineInput.press('Enter');

  const secondPage = page.locator('#openseek-office-surface [data-page-number="2"]');
  await expect(secondPage).toContainText('Second page updated');
  await expect(secondPage).toContainText('PDF attachments retain source references');
  await expect(secondPage).toBeInViewport();
  await expect(page.getByRole('spinbutton')).toHaveValue('2');
  await expect(editToggle).toHaveAttribute('aria-pressed', 'true');

  // Moving directly into another paragraph commits on blur and keeps focus.
  await page.getByTitle('PDF attachments retain source references', { exact: true }).click();
  await inlineInput.fill('Another paragraph');
  await page.getByTitle('Second page updated', { exact: true }).click();
  await expect(secondPage).toContainText('Another paragraph');
  await expect(inlineInput).toBeFocused();
  await inlineInput.fill('Revised again');
  await inlineInput.press('Enter');
  await expect(secondPage).toContainText('Revised again');
  await page.getByTestId('pdf-undo').click();
  await expect(secondPage).toContainText('Second page updated');
  await page.getByTestId('pdf-redo').click();
  await expect(secondPage).toContainText('Revised again');
  expect(app.pageErrors).toEqual([]);
});

async function openPdfEditor(app) {
  const { page } = app;
  await openFile(app, 'report.pdf');
  await expectPdf(page);
  await page.getByTestId('pdf-edit-toggle').click();
  return {
    heading: page.getByTitle('OpenSeek PDF preview', { exact: true }),
    paragraph: page.getByTitle('Selectable first page text', { exact: true }),
    editor: page.locator('[data-pdf-edit-input]'),
  };
}

async function expectRecovery(page, ...drafts) {
  const recovery = page.getByTestId('pdf-recovery');
  await page.locator('#pdf-recovery-toggle').click();
  for (const draft of drafts) await expect(recovery.getByText(draft)).toBeVisible();
}

test('PDF undo and redo return the saved Typst patch to the original workspace', async ({ page }) => {
  const app = await setup(page);
  const patches = [{
    path: '/workspace/docs/report.typ', source_file: 'report.typ',
    before_sha256: 'a'.repeat(64), after_sha256: 'b'.repeat(64),
    hunks: [{ before_start: 0, after_start: 0, before: 'OpenSeek PDF preview', after: 'Updated title' }],
  }];
  app.onRpc('fs.edit_pdf_text', async ({ params }, next) => {
    const reply = await next();
    if (params.kind === 'replace') reply.typst_sync = { kind: 'synced', patches };
    return reply;
  });
  const { heading, editor } = await openPdfEditor(app);
  await heading.click();
  await editor.fill('Updated title');
  await editor.press('Enter');
  await page.getByTestId('pdf-undo').click();
  await page.getByTestId('pdf-redo').click();
  await expect(page.getByTitle('Updated title', { exact: true })).toBeVisible();
  expect(app.requests.filter(r => r.method === 'fs.edit_pdf_text').map(r => r.params)).toMatchObject([
    { workspace: '/workspace', kind: 'replace' },
    { workspace: '/workspace', typst_restore: { direction: 'undo', patches } },
    { workspace: '/workspace', typst_restore: { direction: 'redo', patches } },
  ]);
});

test('End uses the current input while PDF layout is pending', async ({ page }) => {
  const app = await setup(page);
  const gate = Promise.withResolvers();
  app.onRpc('fs.preview_pdf_text', async (_, next) => {
    await gate.promise;
    return next();
  });
  const { heading, editor } = await openPdfEditor(app);
  await heading.click();
  try {
    await editor.press('End');
    await editor.press('x');
    await editor.press('End');
    await editor.press('y');
    await editor.press('Enter');
  } finally {
    gate.resolve();
  }
  await expect.poll(() => app.requests.find(r => r.method === 'fs.edit_pdf_text')?.params.segments)
    .toEqual(['OpenSeek PDF previewxy']);
});

test('PDF page eviction without blur commits the draft exactly once', async ({ page }) => {
  const app = await setup(page);
  const { heading, editor } = await openPdfEditor(app);
  await heading.click();
  await editor.fill('Draft before eviction');
  await editor.evaluate(input => {
    // WebKit removes the focused node without firing blur when PDF.js evicts a page.
    input.addEventListener('blur', ev => ev.stopImmediatePropagation(), { capture: true });
    document.getElementById('openseek-office-surface').__officeViewerPdf.viewer.getPageView(0).reset();
  });
  await expect(page.getByTitle('Draft before eviction', { exact: true })).toBeEnabled();
  expect(app.requests.filter(r => r.method === 'fs.edit_pdf_text')).toHaveLength(1);
});

test('switching PDF blocks cannot commit an unfinished IME composition', async ({ page }) => {
  const app = await setup(page);
  const { heading, paragraph, editor } = await openPdfEditor(app);
  await heading.click();
  await editor.press('End');
  const ime = await page.context().newCDPSession(page);
  await ime.send('Input.imeSetComposition', { text: 'zhong', selectionStart: 5, selectionEnd: 5 });
  await paragraph.click();
  await expect(editor).toHaveValue(/zhong$/);
  await ime.send('Input.insertText', { text: '中' });
  await editor.press('Enter');
  await expect.poll(() => app.requests.filter(r => r.method === 'fs.edit_pdf_text')
    .map(r => r.params.segments.join(''))).toEqual(['OpenSeek PDF preview中']);
});

test('a multiline paste into PDF text is a single native undo step', async ({ page }) => {
  const app = await setup(page);
  const { heading, editor } = await openPdfEditor(app);
  await heading.click();
  await editor.press('End');
  await editor.press('x');
  await page.context().grantPermissions(['clipboard-write']);
  await page.evaluate(() => navigator.clipboard.writeText('a\nb'));
  await editor.press('ControlOrMeta+v');
  await expect(editor).toHaveValue('OpenSeek PDF previewxa b');
  await editor.press('ControlOrMeta+z');
  await expect(editor).toHaveValue('OpenSeek PDF previewx');
});

test('an unmatched active PDF draft survives leaving edit mode after a save', async ({ page }) => {
  const app = await setup(page);
  const gate = Promise.withResolvers();
  app.onRpc('fs.edit_pdf_text', async (_, next) => {
    await gate.promise;
    const reply = await next();
    reply.lines[1].bounds[2] += 1;
    return reply;
  });
  const { heading, paragraph, editor } = await openPdfEditor(app);
  await heading.click();
  try {
    await editor.fill('First change');
    await paragraph.click();
    await editor.fill('Keep this unsubmitted draft');
  } finally {
    gate.resolve();
  }
  await expect(editor).toHaveAttribute('readonly', '');
  await page.getByTestId('pdf-edit-toggle').click();
  await expect(editor).toHaveCount(0);
  await expectRecovery(page, 'Keep this unsubmitted draft');
  expect(app.requests.filter(r => r.method === 'fs.edit_pdf_text')).toHaveLength(1);
});

test('native undo keeps a restored character in its original PDF style run', async ({ page }) => {
  const app = await setup(page);
  app.onRpc('fs.inspect_pdf_text', async (_, next) => {
    const reply = await next();
    const line = reply.lines[0];
    const [span] = line.spans;
    const split = line.text.indexOf('PDF');
    line.spans = [
      { ...span, text: line.text.slice(0, split), carets: span.carets.slice(0, split + 1) },
      { ...span, text: line.text.slice(split),
        carets: span.carets.slice(split).map(([i, x]) => [i - split, x]) },
    ];
    return reply;
  });
  const { heading, editor: field } = await openPdfEditor(app);
  await heading.click();
  await field.press('End');
  await field.press('c');
  await expect(field).toHaveValue('OpenSeek PDF previewc');
  await field.evaluate(el => {
    const start = el.value.indexOf('PDF');
    el.setSelectionRange(start, start + 1);
  });
  await field.press('Backspace');
  await expect(field).toHaveValue('OpenSeek DF previewc');
  await field.press('ControlOrMeta+z');
  await expect(field).toHaveValue('OpenSeek PDF previewc');
  await field.press('Enter');
  await expect.poll(() => app.requests.find(r => r.method === 'fs.edit_pdf_text')?.params.segments)
    .toEqual(['OpenSeek ', 'PDF previewc']);
});

test('undo restores the external revision discovered when entering PDF editing', async ({ page }) => {
  const app = await setup(page);
  await openFile(app, 'report.pdf');
  await expectPdf(page);

  // Change the disk copy before the watcher delivers an event. Inspection
  // must refresh the viewer and seed undo with the same version.
  const office = app.officeFiles['docs/report.pdf'];
  office.pdfLines = app.defaultPdfLines();
  office.pdfLines[1].text = 'External version';
  office.sig = 'external';
  const external = app.buildTwoPagePdfBase64(office.pdfLines);
  office.data_base64 = external;
  await page.getByTestId('pdf-edit-toggle').click();
  const firstPage = page.locator('#openseek-office-surface [data-page-number="1"]');
  await expect(firstPage).toContainText('External version');
  await page.getByTitle('OpenSeek PDF preview', { exact: true }).click();
  const editor = page.locator('[data-pdf-edit-input]');
  await editor.fill('Local change');
  await editor.press('Enter');
  await expect(firstPage).toContainText('Local change');
  await page.getByTestId('pdf-undo').click();
  await expect(page.getByTestId('pdf-redo')).toBeEnabled();
  await expect(firstPage).toContainText('External version');
  expect(office.data_base64).toBe(external);
});

test('PDF editing accepts input during a write and preserves focus across the saved page redraw', async ({ page }) => {
  const app = await setup(page);
  const saves = [];
  const gate = Promise.withResolvers();
  app.onRpc('fs.edit_pdf_text', async (request, next) => {
    saves.push(request.params);
    if (saves.length === 1) await gate.promise;
    return next();
  });
  const { heading, paragraph, editor } = await openPdfEditor(app);
  await heading.click();
  await editor.fill('Saved first');
  try {
    await paragraph.click();
    await expect.poll(() => saves.length).toBe(1);
    await expect(editor).toHaveValue('Selectable first page text');
    await editor.fill('Next draft');
    await expect(editor).toBeFocused();
  } finally {
    gate.resolve();
  }
  await expect(page.locator('#openseek-office-surface [data-page-number="1"]')).toContainText('Saved first');
  await expect(editor).toBeFocused();
  await expect(editor).toHaveValue('Next draft');
  await page.keyboard.insertText('!');
  await editor.press('Enter');
  await expect(page.locator('#openseek-office-surface [data-page-number="1"]')).toContainText('Next draft!');
  expect(saves[1].expected_sig).toBe('office:pdf:edit-1');
  expect(app.pageErrors).toEqual([]);
});

test('a second PDF commit waits for the prior signature and follows renumbered operators', async ({ page }) => {
  const app = await setup(page);
  const saves = [];
  const gate = Promise.withResolvers();
  app.onRpc('fs.edit_pdf_text', async (request, next) => {
    saves.push(request.params);
    if (saves.length !== 1) return next();
    await gate.promise;
    const reply = await next();
    reply.lines[1].block_id = 'p1:s0:o9-9:l1';
    app.officeFiles['docs/report.pdf'].pdfLines[1].line_id = reply.lines[1].block_id;
    return reply;
  });
  const { heading, paragraph, editor } = await openPdfEditor(app);
  await heading.click();
  await editor.fill('First change');
  await editor.press('Enter');
  try {
    await expect.poll(() => saves.length).toBe(1);
    await paragraph.click();
    await editor.fill('Queued change');
    await editor.press('Enter');
    await expect(editor).toHaveCount(0);
    expect(saves).toHaveLength(1);
  } finally {
    gate.resolve();
  }
  await expect.poll(() => saves.length).toBe(2);
  expect(saves[1]).toMatchObject({
    expected_sig: 'office:pdf:edit-1', block_id: 'p1:s0:o9-9:l1', segments: ['Queued change'],
  });
  const pageText = page.locator('#openseek-office-surface [data-page-number="1"]');
  await expect(pageText).toContainText('First change');
  await expect(pageText).toContainText('Queued change');
  expect(app.pageErrors).toEqual([]);
});

test('a PDF conflict preserves committed and still-focused drafts without overwriting the external edit', async ({ page }) => {
  const app = await setup(page);
  const gate = Promise.withResolvers();
  app.onRpc('fs.edit_pdf_text', async () => {
    await gate.promise;
    const office = app.officeFiles['docs/report.pdf'];
    office.sig = 'external';
    office.pdfLines[0].text = 'External version';
    office.data_base64 = app.buildTwoPagePdfBase64(office.pdfLines);
    return { kind: 'conflict', current_sig: office.sig };
  });
  const { heading, paragraph, editor } = await openPdfEditor(app);
  await heading.click();
  await editor.fill('Unwritten paragraph');
  try {
    await paragraph.click();
    await editor.fill('Still typing');
  } finally {
    gate.resolve();
  }
  await expect(page.locator('#openseek-office-surface [data-page-number="1"]')).toContainText('External version');
  await expectRecovery(page, 'Unwritten paragraph', 'Still typing');
  expect(app.requests.filter(r => r.method === 'fs.edit_pdf_text')).toHaveLength(1);
});

function notifyExternalPdfChange(app) {
  const office = app.officeFiles['docs/report.pdf'];
  office.sig = 'external';
  office.pdfLines[1].text = 'External change';
  office.data_base64 = app.buildTwoPagePdfBase64(office.pdfLines);
  const watch = app.requests.findLast(r => r.method === 'fs.watch');
  app.notify('fs.changed', {
    root: '/workspace', generation: watch.params.generation, baseline: false,
    events: [{ kind: 'modify', path: 'docs/report.pdf' }],
  });
}

test('an external update between the PDF write and its reply wins over the saved page', async ({ page }) => {
  const app = await setup(page);
  const gate = Promise.withResolvers();
  let observed = false;
  app.onRpc('fs.edit_pdf_text', async (_, next) => {
    const reply = await next();
    notifyExternalPdfChange(app);
    await gate.promise;
    return reply;
  });
  app.onRpc('fs.stat_files', async (_, next) => {
    const reply = await next();
    if (reply.stats.some(stat => stat.signature.sig === 'external')) observed = true;
    return reply;
  });
  const { heading, editor } = await openPdfEditor(app);
  await heading.click();
  await editor.fill('Saved first');
  try {
    await editor.press('Enter');
    await expect.poll(() => observed).toBe(true);
  } finally {
    gate.resolve();
  }
  const first = page.locator('#openseek-office-surface [data-page-number="1"]');
  await expect(first).toContainText('External change');
  await expect(first).toContainText('Saved first');
});

test('external change while typing keeps the unsubmitted paragraph available for recovery', async ({ page }) => {
  const app = await setup(page);
  const { heading, editor } = await openPdfEditor(app);
  await heading.click();
  await editor.fill('Typing during reload');

  notifyExternalPdfChange(app);

  await expect(page.locator('#openseek-office-surface [data-page-number="1"]')).toContainText('External change');
  await expectRecovery(page, 'Typing during reload');
  expect(app.requests.filter(r => r.method === 'fs.edit_pdf_text')).toHaveLength(0);
});

test('keyboard undo during a pending PDF save survives switching tabs', async ({ page }) => {
  const app = await setup(page);
  const write = Promise.withResolvers();
  const writes = [];
  app.onRpc('fs.edit_pdf_text', async (request, next) => {
    writes.push(request.params.kind);
    if (request.params.kind === 'replace') await write.promise;
    return next();
  });
  await openFile(app, 'report.pdf');
  await expectPdf(page);
  const original = app.officeFiles['docs/report.pdf'].data_base64;
  await page.getByTestId('pdf-edit-toggle').click();
  await page.getByTitle('OpenSeek PDF preview', { exact: true }).click();
  const editor = page.locator('[data-pdf-edit-input]');
  try {
    await editor.fill('Pending change');
    await editor.press('Enter');
    await expect.poll(() => writes.length).toBe(1);
    await page.keyboard.press('Control+z');
    await openFile(app, 'report.docx');
    await expect(page.getByTestId('pdf-edit-toggle')).toHaveCount(0);
  } finally {
    write.resolve();
  }
  await expect.poll(() => writes).toEqual(['replace', 'restore']);
  await expect.poll(() => app.officeFiles['docs/report.pdf'].data_base64).toBe(original);
  await openFile(app, 'report.pdf');
  await expectPdf(page);
  await expect(page.getByTestId('pdf-redo')).toBeEnabled();
  expect(writes).toEqual(['replace', 'restore']);
});

test('undo locks editing during restore and redraws the changed page after navigation', async ({ page }) => {
  const app = await setup(page);
  const gate = Promise.withResolvers();
  app.onRpc('fs.edit_pdf_text', async (request, next) => {
    if (request.params.restore_data_base64) await gate.promise;
    return next();
  });
  await openFile(app, 'report.pdf');
  await expectPdf(page);
  const jump = async n => {
    const input = page.getByRole('spinbutton');
    await input.fill(String(n));
    await input.press('Enter');
    await expect(page.locator(`#openseek-office-surface [data-page-number="${n}"]`)).toBeInViewport();
  };
  await jump(2);
  await page.getByTestId('pdf-edit-toggle').click();
  await page.getByTitle('Second page selection', { exact: true }).click();
  const editor = page.locator('[data-pdf-edit-input]');
  await editor.fill('Changed on page two');
  await editor.press('Enter');
  const second = page.locator('#openseek-office-surface [data-page-number="2"]');
  await expect(second).toContainText('Changed on page two');
  await jump(1);
  await page.getByTestId('pdf-undo').click();
  try {
    await expect(page.getByTitle('OpenSeek PDF preview', { exact: true })).toBeDisabled();
  } finally {
    gate.resolve();
  }
  await expect(page.getByTestId('pdf-redo')).toBeEnabled();
  await expect(page.getByTitle('OpenSeek PDF preview', { exact: true })).toBeEnabled();
  await jump(2);
  await expect(second).toContainText('Second page selection');
  await jump(1);
  await page.getByTestId('pdf-redo').click();
  await expect(page.getByTestId('pdf-undo')).toBeEnabled();
  await jump(2);
  await expect(second).toContainText('Changed on page two');
});

test('a queued PDF edit drains after switching conversations', async ({ page }) => {
  const app = await setup(page, [{ id: 'session-2', title: 'Second conversation', updated_at_ms: 2 }]);
  const first = Promise.withResolvers();
  const writes = [];
  app.onRpc('fs.edit_pdf_text', async (request, next) => {
    writes.push(request.params);
    if (writes.length === 1) await first.promise;
    return next();
  });
  const { heading, paragraph, editor } = await openPdfEditor(app);
  try {
    for (const [block, text] of [[heading, 'First edit'], [paragraph, 'Second edit']]) {
      await block.click();
      await editor.fill(text);
      await editor.press('Enter');
    }
    await expect(editor).toHaveCount(0);
    await expect.poll(() => writes.length).toBe(1);
    await app.openSession('session-2');
  } finally {
    first.resolve();
  }
  await expect.poll(() => app.officeFiles['docs/report.pdf'].pdfLines.slice(0, 2).map(l => l.text))
    .toEqual(['First edit', 'Second edit']);
  expect(writes).toHaveLength(2);
});
