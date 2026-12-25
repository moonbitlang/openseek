import { test, expect } from './support/test.js';
import { readFileSync, mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { CloudHarness, authOrigin, sessionA, sessionB } from './support/cloud_harness.js';

const officeFixtureBase64 = name =>
  readFileSync(new URL(`../fixtures/office/${name}`, import.meta.url)).toString('base64');

// 1x1 blue PNG for raster image excerpt verification.
const tinyPngBase64 =
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

const sampleMarkdown = [
  '# 季度发布说明',
  '',
  '背景与目标概览。',
  '',
  '## 关键交付标准',
  '',
  '本次发布要求 **局部摘录引擎** 仅解析目标片段并高亮核心结论，避免加载整份文档。',
  '',
  '其余附件保持按需打开。',
].join('\n');

const sampleMoonBit = [
  '///|',
  'pub fn compute_budget(items : Array[Int32]) -> Int32 {',
  '  let mut total = 0',
  '  for item in items {',
  '    total += item * 2',
  '  }',
  '  total',
  '}',
].join('\n');

const viewFence = lines =>
  '```openseek-file view\n' + lines.join('\n') + '\n```';

function history(answer) {
  return [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture: 摘录关键文档片段并高亮核心结论。' } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: answer } } },
    { sequence: 3, item: { kind: 'terminal', payload: { kind: 'finished', message: answer } } },
  ];
}

async function capture(page, name) {
  if (process.env.OPENSEEK_UI_CAPTURE_DIR) {
    mkdirSync(process.env.OPENSEEK_UI_CAPTURE_DIR, { recursive: true });
    await page.screenshot({ path: join(process.env.OPENSEEK_UI_CAPTURE_DIR, name) });
  }
}

test('PDF excerpts load before opening the viewer without native stream iteration', async ({ page }) => {
  await page.addInitScript(() => {
    delete ReadableStream.prototype[Symbol.asyncIterator];
    delete ReadableStream.prototype.values;
  });
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = history(viewFence(['path: docs/report.pdf', 'start: page[2]']));
  await app.install();
  await app.goto();
  await app.openSession();

  await expect(page.getByRole('region', { name: 'report.pdf' })).toContainText('Second page selection');
});

test('inline file excerpts render DOCX, XLSX, PPTX, PDF, Markdown, Code, and Image with Option B focus and fallback', async ({ page }) => {
  await page.addInitScript(() => {
    if (window === window.top) {
      localStorage.setItem('openseek.minimal_transcript', 'true');
      localStorage.setItem('openseek.language', 'zh-Hans');
    }
  });
  const docxBase64 = officeFixtureBase64('review-comments.docx');
  const xlsxBase64 = officeFixtureBase64('quarter-sales.xlsx');
  const pptxBase64 = officeFixtureBase64('static-slides.pptx');
  const pdfBase64 = officeFixtureBase64('two-pages.pdf');

  const answer = [
    '下面是核心文档的局部摘录（仅用于直观展示，与正文引用相互独立）：',
    viewFence([
      'path: artifact/review-v1.docx',
      'start: heading:01 阅读与引用',
      'focus: 先展示所选内容的预览 .. 加入上下文',
      'context: 1',
      'caption: 评审章节',
    ]),
    // Second excerpt from the SAME DOCX with an intentionally non-matching focus:
    // verifies shared single fetch + Option B graceful fallback to full-block highlight.
    viewFence([
      'path: artifact/review-v1.docx',
      'start: /docx/body/p[1]',
      'focus: 肯定不存在的短语',
      'context: 0',
    ]),
    viewFence([
      'path: docs/sales.xlsx',
      'start: 季度汇总!C5:C8',
      'context: 1',
      'caption: 季度汇总核心列',
    ]),
    viewFence([
      'path: artifact/deck-v1.pptx',
      'start: slide[2]/shape[2]',
      'focus: Search .. navigation',
      'context: 1',
    ]),
    viewFence([
      'path: docs/report.pdf',
      'start: page[2]',
      'context: 0',
    ]),
    viewFence([
      'path: docs/design.md',
      'start: heading:关键交付标准',
      'focus: 局部摘录引擎 .. 整份文档',
      'context: 1',
    ]),
    viewFence([
      'path: src/budget.mbt',
      'start: L4-L6',
      'focus: total += item * 2',
      'context: 1',
    ]),
    viewFence([
      'path: artifact/preview.png',
      'caption: 状态示意',
    ]),
  ].join('\n\n');

  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = history(answer);
  app.officeFiles['docs/sales.xlsx'] = {
    data_base64: xlsxBase64,
    media_type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    sig: 'sig:xlsx',
  };
  app.officeFiles['docs/report.pdf'] = {
    data_base64: pdfBase64,
    media_type: 'application/pdf',
    sig: 'sig:pdf',
  };
  app.onRpc('fs.read_file', (request, next) => {
    const p = request.params.path;
    if (p.endsWith('review-v1.docx')) {
      return {
        kind: 'binary_content',
        data_base64: docxBase64,
        media_type: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        sig: 'sig:docx',
      };
    }
    if (p.endsWith('sales.xlsx')) {
      return {
        kind: 'binary_content',
        data_base64: xlsxBase64,
        media_type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        sig: 'sig:xlsx',
      };
    }
    if (p.endsWith('deck-v1.pptx')) {
      return {
        kind: 'binary_content',
        data_base64: pptxBase64,
        media_type: 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        sig: 'sig:pptx',
      };
    }
    if (p.endsWith('report.pdf')) {
      return {
        kind: 'binary_content',
        data_base64: pdfBase64,
        media_type: 'application/pdf',
        sig: 'sig:pdf',
      };
    }
    if (p.endsWith('design.md')) {
      return { kind: 'content', absolute: '/workspace/docs/design.md', content: sampleMarkdown, sig: 'sig:md' };
    }
    if (p.endsWith('budget.mbt')) {
      return { kind: 'content', absolute: '/workspace/src/budget.mbt', content: sampleMoonBit, sig: 'sig:mbt' };
    }
    if (p.endsWith('preview.png')) {
      return { kind: 'binary_content', data_base64: tinyPngBase64, media_type: 'image/png', sig: 'sig:png' };
    }
    return next();
  });

  await page.setViewportSize({ width: 1280, height: 960 });
  await app.install();
  await app.goto();
  await app.openSession();

  const cards = page.locator('#transcript .chat-excerpt-card');
  await expect(cards).toHaveCount(8);

  // Scroll through every card so viewport-lazy IntersectionObserver triggers all 8.
  for (let i = 0; i < 8; i++) {
    await cards.nth(i).scrollIntoViewIfNeeded();
    await expect(cards.nth(i)).toHaveAttribute('data-excerpt-state', 'ready', { timeout: 15000 });
  }

  // 1. DOCX heading + Option B span focus match (single contiguous <mark> even across bold runs).
  const docxMatched = cards.nth(0);
  await expect(docxMatched.locator('mark.excerpt-focus')).toHaveCount(1);
  await expect(docxMatched.locator('mark.excerpt-focus')).toContainText('先展示所选内容的预览，确认后再加入上下文');

  // 2. Second DOCX excerpt: Option B focus miss gracefully highlights whole target block without error,
  // and internal AST index `p[1]` is NOT leaked into the user-facing header.
  const docxFallback = cards.nth(1);
  await expect(docxFallback.locator('mark.excerpt-focus')).toHaveCount(0);
  await expect(docxFallback.locator('.excerpt-block.is-target')).toHaveCount(1);
  await expect(docxFallback.locator('.chat-excerpt-loc')).toHaveCount(0);

  // Deduplication: two excerpts from `artifact/review-v1.docx` trigger only ONE fs.read_file!
  const docxReads = app.requests.filter(
    r => r.method === 'fs.read_file' && r.params.path.endsWith('review-v1.docx'),
  );
  expect(docxReads).toHaveLength(1);
  expect(docxReads[0].params.path).toBe('.openseek/sessions/session-1/artifacts/review-v1.docx');

  // 3. XLSX slice renders target sheet table with highlighted cells.
  const xlsxCard = cards.nth(2);
  await expect(xlsxCard.locator('.chat-excerpt-loc')).toContainText('季度汇总 C5:C8');
  await expect(xlsxCard.locator('td.excerpt-cell.is-target')).toHaveCount(4);

  // 4. PPTX single-slide shape excerpt with localized slide label (never leaks `shape[2]`).
  const pptxCard = cards.nth(3);
  await expect(pptxCard.locator('.chat-excerpt-loc')).toHaveText('第 2/2 页');
  await expect(pptxCard.locator('mark.excerpt-focus')).toContainText('Search, zoom and page navigation');

  // 5. PDF single-page text block extraction (no canvas!) with localized page label.
  const pdfCard = cards.nth(4);
  await expect(pdfCard.locator('.chat-excerpt-loc')).toHaveText('第 2/2 页');
  await expect(pdfCard.locator('.excerpt-para')).not.toHaveCount(0);
  await expect(pdfCard.locator('canvas')).toHaveCount(0);

  // 6. Markdown AST excerpt with bold + Option B focus span (heading not duplicated in header).
  const mdCard = cards.nth(5);
  await expect(mdCard.locator('.chat-excerpt-loc')).toHaveCount(0);
  await expect(mdCard.locator('mark.excerpt-focus')).toContainText('局部摘录引擎');
  await expect(mdCard.locator('mark.excerpt-focus')).toContainText('整份文档');

  // 7. Code excerpt with line gutter, localized line range, and Option B exact focus.
  const codeCard = cards.nth(6);
  await expect(codeCard.locator('.chat-excerpt-loc')).toHaveText('第 4–6 行');
  await expect(codeCard.locator('.excerpt-code-line.is-target')).toHaveCount(3);
  await expect(codeCard.locator('mark.excerpt-focus')).toHaveText('total += item * 2');

  // 8. Raster image excerpt renders safely with data URL.
  const imgCard = cards.nth(7);
  await expect(imgCard.locator('img.excerpt-image')).toHaveAttribute('src', /^data:image\/png;base64,/);

  // Capture light & dark visual previews only when OPENSEEK_UI_CAPTURE_DIR is set.
  if (process.env.OPENSEEK_UI_CAPTURE_DIR) {
    await cards.nth(0).scrollIntoViewIfNeeded();
    await capture(page, 'excerpt-light-top.png');
    await cards.nth(3).scrollIntoViewIfNeeded();
    await capture(page, 'excerpt-light-mid.png');
    await cards.nth(5).scrollIntoViewIfNeeded();
    await capture(page, 'excerpt-light-code.png');

    await page.emulateMedia({ colorScheme: 'dark' });
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
    await cards.nth(0).scrollIntoViewIfNeeded();
    await capture(page, 'excerpt-dark-top.png');
    await cards.nth(3).scrollIntoViewIfNeeded();
    await capture(page, 'excerpt-dark-mid.png');
    await cards.nth(5).scrollIntoViewIfNeeded();
    await capture(page, 'excerpt-dark-code.png');
    await page.emulateMedia({ colorScheme: 'light' });
  }

  // Click-to-open on Excel excerpt opens the full Office viewer on the exact sheet & range!
  await cards.nth(2).scrollIntoViewIfNeeded();
  await cards.nth(2).locator('.chat-excerpt-open').click();
  const summary = page.locator('section[data-sheet="季度汇总"]');
  await expect(summary).toBeVisible();
  await expect(summary.locator('td.office-citation-target')).toHaveCount(4);

  // Click-to-open on multi-line code excerpt (`start: L4-L6`) sends single-line `#L4`
  // (never `#L4-L6`, which host/editor openers reject as a literal filename).
  await cards.nth(6).scrollIntoViewIfNeeded();
  await cards.nth(6).locator('.chat-excerpt-open').click();
  await expect
    .poll(() =>
      app.requests.find(
        r => r.method === 'host.open_path' && r.params.path === 'src/budget.mbt#L4',
      ),
    )
    .toBeTruthy();
});

test('Cloud inline excerpts route session artifacts vs workspace files and recover from transient 503 via Retry', async ({ page }) => {
  const docxBase64 = officeFixtureBase64('single-paragraph.docx');
  let failOnce = true;
  const requests = [];

  class ExcerptCloudHarness extends CloudHarness {
    async cloudRequest(route) {
      const request = route.request();
      const url = new URL(request.url());
      const fileMatch = url.pathname.match(/^\/v1\/sessions\/([^/]+)\/files(\/content|\/index)?$/);
      if (fileMatch) {
        const headers = {
          'Access-Control-Allow-Origin': authOrigin,
          'Access-Control-Allow-Headers': 'Authorization, Content-Type, If-None-Match',
          'Access-Control-Allow-Methods': 'GET, HEAD, OPTIONS',
          'Access-Control-Expose-Headers': 'ETag',
          'Cache-Control': 'no-store',
        };
        if (request.method() === 'OPTIONS') return route.fulfill({ status: 204, headers });
        if (fileMatch[2] === '/index') {
          return route.fulfill({ status: 200, headers, contentType: 'application/json', body: JSON.stringify({ files: [] }) });
        }
        const path = url.searchParams.get('path') || '';
        const scope = url.searchParams.get('scope');
        const allowLarge = url.searchParams.get('allow_large');
        requests.push({ path, scope, allowLarge });
        if (path === 'memo-v1.docx' && scope === 'artifact') {
          if (failOnce) {
            failOnce = false;
            return route.fulfill({ status: 503, headers, contentType: 'application/json', body: JSON.stringify({ error: 'busy' }) });
          }
          return route.fulfill({
            status: 200,
            headers: { ...headers, ETag: '"etag-docx"' },
            contentType: 'application/json',
            body: JSON.stringify({
              kind: 'binary_content',
              data_base64: docxBase64,
              media_type: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
              sig: 'etag-docx',
            }),
          });
        }
        if (path === 'src/budget.mbt' && (!scope || scope === 'workspace')) {
          return route.fulfill({
            status: 200,
            headers: { ...headers, ETag: '"etag-mbt"' },
            contentType: 'application/json',
            body: JSON.stringify({
              kind: 'content',
              content: sampleMoonBit,
              absolute: '/workspace/src/budget.mbt',
              sig: 'etag-mbt',
            }),
          });
        }
        return route.fulfill({ status: 404, headers, contentType: 'application/json', body: JSON.stringify({ error: 'not found' }) });
      }
      return super.cloudRequest(route);
    }
  }

  const answer = [
    viewFence([
      'path: artifact/memo-v1.docx',
      'start: /docx/body/p[1]',
      'focus: Walking .. air',
    ]),
    viewFence([
      'path: src/budget.mbt',
      'start: L2-L3',
      'focus: compute_budget',
    ]),
  ].join('\n\n');

  const cloud = new ExcerptCloudHarness(page);
  cloud.histories.set(sessionA, {
    messages: [
      { task_id: 't1', kind: 'user', created_at: 100, data: { content: 'Show cloud inline excerpts.' } },
      { task_id: 't1', kind: 'assistant_message', created_at: 101, data: { content: answer } },
      { task_id: 't1', kind: 'task_finished', created_at: 102, data: { status: 'completed', result: { output: { answer } } } },
    ],
    generating: false,
  });
  await cloud.install();
  await cloud.goto();
  await cloud.open(sessionA);

  const cards = page.locator('#transcript .chat-excerpt-card');
  await expect(cards).toHaveCount(2);

  // Workspace code excerpt loads immediately from scope=workspace with English locale label.
  await expect(cards.nth(1)).toHaveAttribute('data-excerpt-state', 'ready');
  await expect(cards.nth(1).locator('.chat-excerpt-loc')).toHaveText('Lines 2–3');
  await expect(cards.nth(1).locator('mark.excerpt-focus')).toHaveText('compute_budget');

  // Artifact DOCX fails once with 503 -> displays Retry button -> clicking Retry recovers cleanly!
  await expect(cards.nth(0)).toHaveAttribute('data-excerpt-state', 'error');
  const retryBtn = cards.nth(0).locator('[data-excerpt-retry]');
  await expect(retryBtn).toBeVisible();
  await retryBtn.click();
  await expect(cards.nth(0)).toHaveAttribute('data-excerpt-state', 'ready');
  await expect(cards.nth(0).locator('mark.excerpt-focus')).toContainText('Walking on imported air');

  expect(requests.some(r => r.path === 'memo-v1.docx' && r.scope === 'artifact' && r.allowLarge === 'true')).toBe(true);
  expect(requests.some(r => r.path === 'src/budget.mbt' && (!scopeIsArtifact(r)) && r.allowLarge === 'true')).toBe(true);

  // Clicking multi-line code excerpt in Cloud mode must strip `#L2` cleanly (zero `#L2-L3` 404).
  await cards.nth(1).locator('.chat-excerpt-open').click();
  await expect(page.locator('.editor-tab')).toContainText('budget.mbt');
  expect(requests.some(r => r.path.includes('#L'))).toBe(false);
});

function scopeIsArtifact(r) {
  return r.scope === 'artifact';
}

test('streaming unclosed view fence defers excerpt reads and session switch isolates same artifact path', async ({ page }) => {
  const docA = officeFixtureBase64('single-paragraph.docx');
  const docB = officeFixtureBase64('review-comments.docx');
  const fetched = [];

  class SessionExcerptCloudHarness extends CloudHarness {
    async cloudRequest(route) {
      const request = route.request();
      const url = new URL(request.url());
      const fileMatch = url.pathname.match(/^\/v1\/sessions\/([^/]+)\/files(\/content|\/index)?$/);
      if (fileMatch) {
        const sid = fileMatch[1];
        const headers = {
          'Access-Control-Allow-Origin': authOrigin,
          'Access-Control-Allow-Headers': 'Authorization, Content-Type, If-None-Match',
          'Access-Control-Allow-Methods': 'GET, HEAD, OPTIONS',
          'Access-Control-Expose-Headers': 'ETag',
          'Cache-Control': 'no-store',
        };
        if (request.method() === 'OPTIONS') return route.fulfill({ status: 204, headers });
        if (fileMatch[2] === '/index') {
          return route.fulfill({ status: 200, headers, contentType: 'application/json', body: JSON.stringify({ files: [] }) });
        }
        const path = url.searchParams.get('path') || '';
        const scope = url.searchParams.get('scope') || 'workspace';
        fetched.push({ sid, path, scope });
        if (path === 'shared-v1.docx' && scope === 'artifact') {
          const isA = sid === sessionA;
          return route.fulfill({
            status: 200,
            headers: { ...headers, ETag: isA ? '"etag-a"' : '"etag-b"' },
            contentType: 'application/json',
            body: JSON.stringify({
              kind: 'binary_content',
              data_base64: isA ? docA : docB,
              media_type: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
              sig: isA ? 'etag-a' : 'etag-b',
            }),
          });
        }
        return route.fulfill({ status: 404, headers, contentType: 'application/json', body: JSON.stringify({ error: 'not found' }) });
      }
      return super.cloudRequest(route);
    }
  }

  const cloud = new SessionExcerptCloudHarness(page);
  // Session A: still generating with an unclosed fence -> must NOT mount excerpt card or fetch!
  cloud.histories.set(sessionA, {
    messages: [
      { task_id: 'ta', kind: 'user', created_at: 100, data: { content: 'Stream excerpt.' } },
      {
        task_id: 'ta',
        kind: 'assistant_message',
        created_at: 101,
        data: { content: '```openseek-file view\npath: artifact/shared-v1.docx\nstart: /docx/body/p[1]' },
      },
    ],
    generating: true,
  });
  // Session B: completed with SAME `artifact/shared-v1.docx` path but different document!
  const answerB = viewFence([
    'path: artifact/shared-v1.docx',
    'start: /docx/body/p[1]',
  ]);
  cloud.histories.set(sessionB, {
    messages: [
      { task_id: 'tb', kind: 'user', created_at: 200, data: { content: 'Show session B excerpt.' } },
      { task_id: 'tb', kind: 'assistant_message', created_at: 201, data: { content: answerB } },
      { task_id: 'tb', kind: 'task_finished', created_at: 202, data: { status: 'completed', result: { output: { answer: answerB } } } },
    ],
    generating: false,
  });

  await cloud.install();
  await cloud.goto();
  await cloud.open(sessionA);
  await expect(page.locator('#transcript .chat-excerpt-card')).toHaveCount(0);
  expect(fetched.filter(f => f.path === 'shared-v1.docx')).toHaveLength(0);

  // Switch to session B: loads session B's `shared-v1.docx` (review-comments.docx) cleanly.
  await cloud.open(sessionB);
  const cardB = page.locator('#transcript .chat-excerpt-card');
  await expect(cardB).toHaveCount(1);
  await expect(cardB).toHaveAttribute('data-excerpt-state', 'ready');
  await expect(cardB).toContainText('产品评审');

  // Now complete session A and switch back: must isolate by session and show session A's doc (not B's)!
  const answerA = viewFence([
    'path: artifact/shared-v1.docx',
    'start: /docx/body/p[1]',
  ]);
  cloud.histories.set(sessionA, {
    messages: [
      { task_id: 'ta', kind: 'user', created_at: 100, data: { content: 'Stream excerpt.' } },
      { task_id: 'ta', kind: 'assistant_message', created_at: 101, data: { content: answerA } },
      { task_id: 'ta', kind: 'task_finished', created_at: 102, data: { status: 'completed', result: { output: { answer: answerA } } } },
    ],
    generating: false,
  });
  await cloud.open(sessionA);
  const cardA = page.locator('#transcript .chat-excerpt-card');
  await expect(cardA).toHaveCount(1);
  await expect(cardA).toHaveAttribute('data-excerpt-state', 'ready');
  await expect(cardA).toContainText('Walking on imported air');
  expect(fetched.some(f => f.sid === sessionA && f.path === 'shared-v1.docx')).toBe(true);
  expect(fetched.some(f => f.sid === sessionB && f.path === 'shared-v1.docx')).toBe(true);
});
