import { test, expect } from './support/test.js';
import { readFileSync } from 'node:fs';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { pinchZoom } from './support/office_zoom.js';

async function expectZoomIn(content, zoom) {
  const width = () => content.evaluate(node => node.getBoundingClientRect().width);
  const before = await width();
  await zoom();
  await expect.poll(width).toBeGreaterThan(before);
}

async function annotateSelection(preview) {
  await expect(preview.locator('textarea')).toBeVisible();
  await expect(preview).not.toHaveAttribute('title', '');
  const source = await preview.getAttribute('title');
  await preview.locator('textarea').fill(source.slice(source.indexOf('\n') + 1).trim() || 'Inspect selected cells');
  await preview.getByRole('checkbox').check();
  await preview.locator('textarea').press('Enter');
}

test('saved citations show Office feedback inline and code feedback on hover', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  const comment = 'Revise this explanation. '.repeat(5) + '\nKeep <script> as plain text. 修改这里。';
  const codeComment = 'Handle the empty case.\nRetain the existing behavior.';
  const prompt = '> Show the browser fixture\n\nExplain the changes.';
  const selection = (comment) => `<office_selection>\n${JSON.stringify({
    schema: 'office.selection.materialized.v1',
    selection: { text: 'Selected passage', pages: [2] },
    source: { file: '/workspace/docs/report.docx' },
    ...(comment === undefined ? {} : { comment }),
  })}\n</office_selection>`;
  app.sessionEvents = [{ sequence: 1, item: { kind: 'user', payload: { content: [
    prompt,
    '', '<user_mentions>',
    selection(comment),
    '<annotation file="src/main.mbt" lines="2-3" side="original">',
    '<quote>', 'let count = 0', '</quote>',
    '<user_comment>', codeComment, '</user_comment>',
    '</annotation>',
    selection(),
    '<file path="README.md"/>',
    '</user_mentions>',
  ].join('\n') } } }];
  await app.install();
  await app.goto();
  await app.openSession();
  const sent = page.locator('.msg.user');
  await expect(sent.locator('.mention-chip')).toHaveCount(4);
  await expect(sent.getByTitle(codeComment, { exact: true })).toContainText('src/main.mbt:2-3');
  await expect(sent.locator('.msg-content')).toHaveText([comment, prompt]);
  await expect(sent.locator('script')).toHaveCount(0);
});

test('the sales demonstration workbook opens both sheets and quotes calculated cells', async ({ page }) => {
  await page.setViewportSize({ width: 1600, height: 1000 });
  const app = new DesktopBrowserHarness(page);
  app.officeFiles['docs/季度销售演示.xlsx'] = {
    data_base64: readFileSync(new URL('../fixtures/office/quarter-sales.xlsx', import.meta.url)).toString('base64'),
    media_type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    sig: 'office:quarter-sales',
  };
  app.directoryEntries['/workspace'] = [{ name: 'docs', is_dir: true }];
  app.directoryEntries['/workspace/docs'] = [{ name: '季度销售演示.xlsx', is_dir: false }];
  app.searchFiles = ['docs/季度销售演示.xlsx'];
  await app.install();
  await app.goto();
  await app.openSession();
  await page.getByRole('button', { name: 'Hide sidebar', exact: true }).click();
  await app.openQuickOpen();
  await page.locator('#quick-open-input').fill('季度销售演示.xlsx');
  await page.getByRole('option', { name: /季度销售演示\.xlsx/ }).click();

  const detail = page.locator('section[data-sheet="销售明细"]');
  const summary = page.locator('section[data-sheet="季度汇总"]');
  await expect(detail).toBeVisible();
  await expect(summary).toBeHidden();
  await expect(detail.locator('td[data-cell="E11"]')).toHaveText('¥195,855.00');
  const firstCell = detail.locator('td[data-cell="A1"]');
  await expectZoomIn(firstCell, () => pinchZoom(page, firstCell));
  await expect(page.locator('td[data-formula]')).toHaveCount(20);
  await page.getByRole('tab', { name: '季度汇总', exact: true }).click();
  await expect(summary).toBeVisible();
  await expect(detail).toBeHidden();
  await expect(summary.locator('td[data-cell="C8"]')).toHaveText('¥195,855.00');
  await summary.locator('td[data-cell="C5"]').click();
  const preview = page.locator('#office-feedback-input');
  await expect(preview).toBeVisible();
  await expect.poll(() => preview.getAttribute('title')).toContain('季度汇总!C5');
  await expect.poll(() => preview.getAttribute('title')).toContain('¥53,820.00');
  await expect(page.locator('.mention-chip')).toHaveCount(0);
  await annotateSelection(preview);
  await expect(page.locator('.mention-chip')).toContainText('季度汇总!C5');
  await page.getByRole('tab', { name: '销售明细', exact: true }).click();
  await expect(detail).toBeVisible();
  await expect(detail.locator('td[data-cell="E5"]')).toHaveText('¥23,880.00');
});

test('Word renders DOCX toolbar, zoom, search, fonts, and accumulates confirmed selections', async ({ page }) => {
  await page.clock.install();
  const app = new DesktopBrowserHarness(page);
  app.directoryEntries['/workspace'] = [{ name: 'docs', is_dir: true }];
  app.directoryEntries['/workspace/docs'] = [{ name: 'report.docx', is_dir: false }];
  app.searchFiles = ['docs/report.docx'];
  await app.install();
  await app.goto();
  await app.openSession();
  await page.getByRole('button', { name: 'Hide sidebar', exact: true }).click();
  await app.openQuickOpen();
  await page.locator('#quick-open-input').fill('report.docx');
  await page.getByRole('option', { name: /report\.docx/ }).click();
  const wordPage = page.locator('#openseek-office-surface .word-page').first();
  await expect(wordPage).toContainText('Walking on imported air');
  await expect(page.locator('.viewer-notice')).toBeHidden();
  const zoomIn = page.getByRole('button', { name: 'Zoom in', exact: true });
  await expectZoomIn(wordPage, () => zoomIn.click());
  await expectZoomIn(wordPage, () => pinchZoom(page, wordPage.locator('svg text').first()));
  const find = page.locator('.office-viewer-toolbar').getByRole('searchbox');
  await find.fill('Walking');
  await expect(wordPage.locator('text.office-search-hit')).toContainText('Walking');
  await find.fill('');
  const fonts = page.getByRole('button', { name: 'Document fonts', exact: true });
  await fonts.click();
  await expect(fonts).toHaveAttribute('aria-pressed', 'true');

  // Exercise the browser's native SVG Range path used by office-viewer. The
  // viewer's document-level selectionchange listener then emits its JSON
  // envelope through the real Rabbita command bridge.
  const wordText = page.locator('.word-page svg text').first();
  const selectWord = async (end) => wordText.evaluate((element, end) => {
    const range = document.createRange();
    if (end) {
      range.setStart(element.firstChild, 0);
      range.setEnd(element.firstChild, end);
    } else range.selectNodeContents(element);
    const selection = window.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    document.dispatchEvent(new Event('selectionchange'));
  }, end);
  const preview = page.locator('#office-feedback-input');
  await wordText.dispatchEvent('pointerdown', { button: 0, isPrimary: true });
  await selectWord();
  // Let selection work run during the held drag, without sleeping.
  await expect.poll(() => page.evaluate(() => getSelection().toString())).toContain('Walking');
  await page.clock.runFor(500);
  await expect(preview).toBeHidden();
  await wordText.dispatchEvent('pointerup', { button: 0, isPrimary: true });
  await expect(preview).toBeVisible();
  await expect.poll(() => preview.getAttribute('title')).toContain('report.docx');
  await expect.poll(() => preview.getAttribute('title')).toContain('Walking on imported air');
  await expect(page.locator('.mention-chip')).toHaveCount(0);
  await preview.locator('textarea').fill('Inspect this paragraph');
  await expect(preview.locator('.feedback-source-selection').first()).toBeVisible();
  await preview.locator('textarea').press('Escape');
  await expect(preview.locator('.feedback-source-selection')).toHaveCount(0);
  await expect(preview).toBeHidden();
  await expect(page.locator('.mention-chip')).toHaveCount(0);
  await selectWord();
  await expect(preview).toBeVisible();
  await annotateSelection(preview);
  await expect(preview).toBeHidden();
  await expect(page.locator('.mention-chip')).toContainText('report.docx');
  await expect(page.locator('.mention-chip')).toContainText('Walking on imported air');
  await expect(page.locator('.mention-chip .mention-body')).toHaveAttribute('title', /Walking on imported air/);
  await selectWord(7);
  await expect.poll(() => preview.getAttribute('title')).toContain('Walking');
  await expect(page.locator('.mention-chip')).toHaveCount(1);
  await annotateSelection(preview);
  await expect(page.locator('.mention-chip')).toHaveCount(2);
  // Reaccepting the same passage keeps a single copy of that quotation.
  await selectWord(7);
  await expect(preview).toBeVisible();
  await annotateSelection(preview);
  await expect(page.locator('.mention-chip')).toHaveCount(2);

  await page.locator('#task').fill('Explain the selected Office text');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(request => request.method === 'agent.start')?.params.task)
    .toContain('<office_selection>');
  const task = app.requests.find(request => request.method === 'agent.start').params.task;
  expect(task).toContain('office.selection.materialized.v1');
  expect(task).toContain('Walking on imported air');
  expect(task).toContain('/workspace/docs/report.docx');
  expect(task).toContain('Explain the selected Office text');
  expect([...task.matchAll(/<office_selection>([\s\S]*?)<\/office_selection>/g)]).toHaveLength(2);
});

test('Excel renders calculated cells, owns annotation shortcuts, tracks highlights across zoom/scroll, and sends confirmed ranges', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.directoryEntries['/workspace'] = [{ name: 'docs', is_dir: true }];
  app.directoryEntries['/workspace/docs'] = [{ name: 'book1.xlsx', is_dir: false }];
  app.searchFiles = ['docs/book1.xlsx'];
  await app.install();
  await app.goto();
  await app.openSession();
  await page.getByRole('button', { name: 'Hide sidebar', exact: true }).click();
  await app.openQuickOpen();
  await page.locator('#quick-open-input').fill('book1.xlsx');
  await page.getByRole('option', { name: /book1\.xlsx/ }).click();
  await expect(page.locator('#openseek-office-surface')).toBeVisible();
  await expect(page.locator('.sheet-document table').first()).toBeVisible();
  // E11 is an uncached formula in the fixture (B2+B3). The Office surface
  // must show the calculated result instead of exposing formula-pending text.
  await expect(page.locator('td[data-cell="E11"]')).toHaveText('43');

  // Selection owns annotation shortcuts without stealing them from other inputs.
  const cells = page.locator('.sheet-document:visible td[data-cell]');
  const feedbackBox = page.locator('#office-feedback-input');
  const feedbackInput = feedbackBox.locator('textarea');
  const taskInput = page.locator('#task');
  for (const shortcut of ['Control+i', 'Meta+i']) {
    await taskInput.fill('Keep the conversation draft');
    await cells.first().click();
    await expect(feedbackInput).toBeVisible();
    await page.keyboard.press(shortcut);
    await expect(feedbackInput).toBeFocused();
    await feedbackInput.fill('Cell annotation');
    await taskInput.click();
    await page.keyboard.press(shortcut);
    await expect(taskInput).toBeFocused();
    await expect(taskInput).toHaveValue('Keep the conversation draft');
    await expect(feedbackInput).toHaveValue('Cell annotation');
    await feedbackInput.press('Escape');
    await expect(feedbackInput).toBeHidden();
  }
  await taskInput.fill('');

  // Annotation highlights retain the full source range while the live selection moves and across zoom.
  const cell = address => page.locator(`.sheet-document section:not([hidden]) td[data-cell="${address}"]`);
  const dragRange = async (from, to) => {
    const start = await from.boundingBox();
    const end = await to.boundingBox();
    await page.mouse.move(start.x + start.width / 2, start.y + start.height / 2);
    await page.mouse.down();
    await page.mouse.move(end.x + end.width / 2, end.y + end.height / 2);
    await page.mouse.up();
  };
  await dragRange(cell('A1'), cell('B2'));
  await expect(feedbackInput).toBeVisible();
  await expect(feedbackBox).toHaveAttribute('title', /A1:B2/);
  await feedbackInput.fill('Explain the original four cells');
  await cell('A1').click();
  await expect(page.locator('.office-cell-selected')).toHaveCount(1);
  await expect(feedbackBox).toHaveAttribute('title', /A1:B2/);
  await expect(feedbackInput).toHaveValue('Explain the original four cells');
  const highlightedCells = () => page.evaluate(() => {
    const highlights = [...document.querySelectorAll('.feedback-source-selection')].map(el => el.getBoundingClientRect());
    return [...document.querySelectorAll('.sheet-document section:not([hidden]) td[data-cell]')].filter(cell => {
      const rect = cell.getBoundingClientRect();
      const x = rect.left + rect.width / 2, y = rect.top + rect.height / 2;
      return highlights.some(h => h.left <= x && x < h.right && h.top <= y && y < h.bottom);
    }).map(cell => cell.dataset.cell).sort();
  });
  await expect.poll(highlightedCells).toEqual(['A1', 'A2', 'B1', 'B2']);
  await page.getByRole('button', { name: 'Zoom in', exact: true }).click();
  await expect.poll(highlightedCells).toEqual(['A1', 'A2', 'B1', 'B2']);
  await feedbackBox.getByRole('checkbox').check();
  await feedbackInput.press('Enter');
  await expect(feedbackInput).toBeHidden();
  await expect(page.locator('.feedback-source-selection')).toHaveCount(0);

  // Ranges preview cell contents, cancel on Escape, and retain separately confirmed context.
  await pinchZoom(page, cells.first());
  const preview = page.locator('#office-feedback-input');
  const secondCell = cells.nth(Math.min(1, await cells.count() - 1));
  await dragRange(cells.first(), secondCell);
  await expect(preview).toBeVisible();
  await expect.poll(() => preview.getAttribute('title')).toContain('A1:B1');
  await expect.poll(() => preview.getAttribute('title')).toContain(await cells.first().innerText());
  await expect(page.locator('.mention-chip')).toHaveCount(1);
  await preview.locator('textarea').press('Escape');
  await expect(preview).toBeHidden();
  await expect(page.locator('.mention-chip')).toHaveCount(1);
  await dragRange(cells.first(), secondCell);
  await expect(preview).toBeVisible();
  await annotateSelection(preview);
  await expect(preview).toBeHidden();
  await expect(page.locator('.mention-chip')).toHaveCount(2);
  await expect(page.locator('.mention-chip').nth(1)).toContainText('book1.xlsx');
  await expect(page.locator('.mention-chip').nth(1)).toContainText('A1:B1');
  await cells.first().click();
  await expect.poll(() => preview.getAttribute('title')).toContain('!A1');
  await expect(page.locator('.mention-chip')).toHaveCount(2);
  await annotateSelection(preview);
  await expect(page.locator('.mention-chip')).toHaveCount(3);

  // Annotation hides outside either horizontal edge and restores its draft.
  const table = page.locator('.sheet-document:visible table').first();
  await table.evaluate(element => { element.style.minWidth = '3000px'; });
  const row = table.locator('tr').filter({ has: page.locator('td[data-cell]') }).first();
  const rowCells = row.locator('td[data-cell]');
  const scroll = async edge => table.evaluate((element, edge) => {
    let viewport = element.parentElement;
    while (viewport && !(viewport.scrollWidth > viewport.clientWidth &&
      /auto|scroll/.test(getComputedStyle(viewport).overflowX))) {
      viewport = viewport.parentElement;
    }
    if (!viewport) throw new Error('Expected a horizontally scrollable sheet');
    viewport.scrollLeft = edge === 'right' ? viewport.scrollWidth : 0;
  }, edge);
  for (const [edgeCell, home, away] of [
    [rowCells.first(), 'left', 'right'],
    [rowCells.last(), 'right', 'left'],
  ]) {
    await scroll(home);
    const point = await edgeCell.evaluate(element => {
      const bounds = element.getBoundingClientRect();
      let left = bounds.left, right = bounds.right;
      for (let parent = element.parentElement; parent; parent = parent.parentElement) {
        if (/auto|scroll|hidden/.test(getComputedStyle(parent).overflowX)) {
          const clip = parent.getBoundingClientRect();
          left = Math.max(left, clip.left);
          right = Math.min(right, clip.right);
        }
      }
      if (right <= left) throw new Error('Selected cell must intersect the viewport');
      return { x: (left + right) / 2, y: bounds.top + bounds.height / 2 };
    });
    await page.mouse.click(point.x, point.y);
    await expect(feedbackInput).toBeVisible();
    await feedbackInput.fill(`Retain ${home} draft`);
    await scroll(away);
    await expect(feedbackInput).toBeHidden();
    await scroll(home);
    await expect(feedbackInput).toBeVisible();
    await expect(feedbackInput).toHaveValue(`Retain ${home} draft`);
    await feedbackInput.press('Escape');
    await expect(feedbackInput).toBeHidden();
  }

  await taskInput.fill('Inspect the selected cells');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(request => request.method === 'agent.start')?.params.task)
    .toContain('<office_selection>');
  const task = app.requests.find(request => request.method === 'agent.start').params.task;
  expect(task).toContain('office.selection.materialized.v1');
  expect(task).toContain('/workspace/docs/book1.xlsx');
  expect(task).toContain('Inspect the selected cells');
  const selections = [...task.matchAll(/<office_selection>([\s\S]*?)<\/office_selection>/g)].map(m => JSON.parse(m[1]));
  expect(selections).toHaveLength(3);
  expect(selections[0].selection.range).toBe('A1:B2');
  expect(selections[0].comment).toBe('Explain the original four cells');
  expect(selections[1].selection.kind).toBe('excel');
  expect(selections[1].selection.range).toBe('A1:B1');
});


test('Word comments reveal their source paragraphs and quote only after confirmation', async ({ page }) => {
  await page.setViewportSize({ width: 1600, height: 1000 });
  const app = new DesktopBrowserHarness(page);
  app.officeFiles['docs/comments.docx'] = {
    data_base64: readFileSync(new URL('../fixtures/office/review-comments.docx', import.meta.url)).toString('base64'),
    media_type: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    sig: 'office:comments',
  };
  app.directoryEntries['/workspace'] = [{ name: 'docs', is_dir: true }];
  app.directoryEntries['/workspace/docs'] = [{ name: 'comments.docx', is_dir: false }];
  app.searchFiles = ['docs/comments.docx'];
  await app.install();
  await app.goto();
  await app.openSession();
  await page.getByRole('button', { name: 'Hide sidebar', exact: true }).click();
  await app.openQuickOpen();
  await page.locator('#quick-open-input').fill('comments.docx');
  await page.getByRole('option', { name: /comments\.docx/ }).click();

  const rail = page.locator('.office-context-rail');
  await expect(rail).toBeVisible();
  if (!await rail.evaluate(element => element.open)) await rail.locator('summary').click();
  const cards = rail.locator('.office-context-placed > .office-context-card');
  await expect(cards).toHaveCount(3);
  await expect(rail.locator('.office-context-unplaced > .office-context-card')).toHaveCount(0);
  await expect(cards.first().locator('.office-context-location')).toContainText(/\b1\b/);
  await expect(cards.first().locator('.office-context-quote')).toContainText('打开文档后');
  expect(await cards.allTextContents()).not.toEqual(expect.arrayContaining([
    expect.stringMatching(/docx\.comment:|p\[\d+\]|Resolution unknown|context only/),
  ]));

  await cards.nth(1).getByRole('button', { name: 'Show source', exact: true }).click();
  // The highlighted source must match this comment, regardless of SVG text splitting.
  await expect.poll(async () => (await page.locator('.office-annotation-focus').allTextContents()).join(''))
    .toContain('复杂问题可能需要引用不同段落');
  await expect(page.locator('#office-feedback-input')).toBeHidden();
  await cards.first().getByRole('button', { name: 'Quote comment', exact: true }).click();
  const preview = page.locator('#office-feedback-input');
  await expect(preview).toBeVisible();
  await expect.poll(() => preview.getAttribute('title')).toContain('建议保留明确的');
  await expect(page.locator('.mention-chip')).toHaveCount(0);
  await preview.locator('textarea').press('Escape');
  await expect(page.locator('.mention-chip')).toHaveCount(0);
  await cards.first().getByRole('button', { name: 'Quote comment', exact: true }).click();
  await annotateSelection(preview);
  await expect(page.locator('.mention-chip')).toHaveCount(1);
  await expect(page.locator('.mention-chip')).toContainText('建议保留明确的');

  await rail.locator('summary').click();
  await expect(rail).not.toHaveAttribute('open');
  await expect(cards.first()).toBeHidden();
});

test('PowerPoint opens every slide with searchable text, cropped images and page navigation', async ({ page }) => {
  test.setTimeout(90_000);
  await page.setViewportSize({ width: 1600, height: 1000 });
  const app = new DesktopBrowserHarness(page);
  app.officeFiles['docs/slides.pptx'] = {
    data_base64: readFileSync(new URL('../fixtures/office/static-slides.pptx', import.meta.url)).toString('base64'),
    media_type: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    sig: 'office:static-slides',
  };
  app.directoryEntries['/workspace'] = [{ name: 'docs', is_dir: true }];
  app.directoryEntries['/workspace/docs'] = [{ name: 'slides.pptx', is_dir: false }];
  app.searchFiles = ['docs/slides.pptx'];
  await app.install();
  await app.goto();
  await app.openSession();
  await page.getByRole('button', { name: 'Hide sidebar', exact: true }).click();
  await app.openQuickOpen();
  await page.locator('#quick-open-input').fill('slides.pptx');
  await expect(page.getByRole('option', { name: /slides\.pptx/ })).toBeVisible();
  await page.locator('#quick-open-input').press('Enter');
  const surface = page.locator('#openseek-office-surface');
  const slides = surface.locator('.pptx-slide');
  await expect(slides).toHaveCount(2);
  await expect(slides.first()).toContainText('PPTX preview');
  await expect(slides.nth(1)).toContainText('Second slide');
  for (const slide of await slides.all()) {
    await expect(slide.locator('svg image')).toBeVisible();
    await expect(slide.locator('svg clipPath')).toBeAttached();
  }
  await expect(page.getByRole('button', { name: 'Document fonts', exact: true })).toHaveCount(0);
  const slideRail = page.getByRole('navigation').filter({ has: page.locator('#openseek-office-slide-list') });
  const toggleButton = page.getByRole('button', { name: 'Page thumbnails', exact: true });
  const fitButton = page.getByRole('button', { name: 'Fit page width', exact: true });
  await expect(toggleButton).toHaveAttribute('aria-pressed', 'false');
  await expect(slideRail).toBeHidden();
  await expect(fitButton).toHaveAttribute('aria-pressed', 'true');
  // Default open fits the full slide cleanly inside the surface without horizontal overflow.
  await expect.poll(async () => {
    const surfaceBox = await surface.boundingBox();
    const slideBox = await slides.first().boundingBox();
    return Boolean(surfaceBox && slideBox && slideBox.width <= surfaceBox.width + 1);
  }).toBe(true);
  const surfaceBoxClosed = await surface.boundingBox();
  const slideWidth = () => slides.first().evaluate(slide => slide.getBoundingClientRect().width);
  const closedWidth = await slideWidth();

  // Opening the slide overview rail renders thumbnails and keeps the slide unobstructed.
  await toggleButton.click();
  await expect(toggleButton).toHaveAttribute('aria-pressed', 'true');
  await expect(slideRail).toBeVisible();
  const thumbnails = page.locator('#openseek-office-slide-list button');
  await expect(thumbnails).toHaveCount(2);
  await expect.poll(async () => {
    const railBox = await slideRail.boundingBox();
    const surfaceBox = await surface.boundingBox();
    const slideBox = await slides.first().boundingBox();
    return Boolean(
      railBox &&
      surfaceBox &&
      slideBox &&
      slideBox.x >= railBox.x + railBox.width - 1 &&
      slideBox.x + slideBox.width <= surfaceBox.x + surfaceBox.width + 1,
    );
  }).toBe(true);
  const surfaceBoxOpen = await surface.boundingBox();
  expect(surfaceBoxClosed.width).toBeGreaterThan(surfaceBoxOpen.width);
  await expect.poll(slideWidth).toBeLessThan(closedWidth);

  await page.locator('.office-viewer-toolbar').getByRole('searchbox').fill('Second');
  await expect(slides.nth(1).locator('text.office-search-hit')).toContainText('Second');
  await page.locator('.office-viewer-toolbar').getByRole('searchbox').fill('');
  await thumbnails.nth(1).click();
  await expect(thumbnails.nth(1)).toHaveAttribute('aria-current', 'page');

  // Hiding from the rail restores full width and refits the slide zoom.
  await slideRail.getByRole('button').filter({ hasNot: page.locator('canvas, svg[viewBox]') }).click();
  await expect(slideRail).toBeHidden();
  await expect(toggleButton).toHaveAttribute('aria-pressed', 'false');
  await expect.poll(async () => (await surface.boundingBox())?.width ?? 0).toBeGreaterThan(surfaceBoxOpen.width);
  await expect.poll(slideWidth).toBeCloseTo(closedWidth, 0);

  const zoomIn = page.getByRole('button', { name: 'Zoom in', exact: true });
  await expectZoomIn(slides.nth(1), () => zoomIn.click());
  await expectZoomIn(slides.nth(1), () => pinchZoom(page, slides.nth(1).locator('svg text').first()));
  await toggleButton.click();
  await expect(slideRail).toBeVisible();
  await thumbnails.nth(1).click();
  const box = await slides.nth(1).boundingBox();
  await page.getByRole('button', { name: 'Annotate region', exact: true }).click();
  await expect(page.locator('.office-region-capture')).toBeVisible();
  await page.mouse.move(box.x+40,box.y+45);
  await page.mouse.down();
  await page.mouse.move(box.x+300,box.y+160,{steps:8});
  await page.mouse.up();
  const feedback = page.locator('.pdf-capture-feedback');
  await expect(feedback.locator('textarea')).toBeVisible();
  await feedback.locator('textarea').fill('Inspect this slide');
  await feedback.getByRole('checkbox').check();
  await feedback.locator('.agent-feedback-input-action').click();
  await expect(page.locator('.composer-image img')).toHaveCount(1);
  await page.locator('#send').click();
  await expect.poll(() => app.requests.filter(r => r.method === 'agent.start').length).toBe(1);
  const request = app.requests.find(r => r.method === 'agent.start');
  const params = JSON.stringify(request.params);
  expect(params).toContain('pptx');
  expect(params).toContain('office-region');
  expect(params).toContain('Inspect this slide');
});
