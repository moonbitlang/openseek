import { test, expect } from './support/test.js';
import { pagedPdf } from './support/page_thumbnail_fixtures.js';
import { createHash } from 'node:crypto';
import { CloudHarness, authOrigin, cloudOrigin, sessionA, sessionB } from './support/cloud_harness.js';

function contentETag(item) {
  const bytes = item.kind === 'binary_content' ? Buffer.from(item.data_base64, 'base64') : item.content;
  return `W/"content-v1-${createHash('sha256').update(bytes).digest('hex')}"`;
}

class CloudFilesHarness extends CloudHarness {
  constructor(page, options) {
    super(page, options);
    this.fileRequests = [];
    this.directories = new Map();
    this.indexes = new Map();
    this.contents = new Map();
    for (const session of [sessionA, sessionB]) {
      this.indexes.set(session, ['src/hello #.mbt']);
      this.directories.set(`${session}:`, [{ name: 'src', is_dir: true }]);
      this.directories.set(`${session}:src`, [{ name: 'hello #.mbt', is_dir: false }]);
      this.contents.set(`${session}:src/hello #.mbt`, {
        kind: 'content', content: `// ${session}\nfn hello() -> String { "Cloud text" }`,
        sig: `sig-${session}`, absolute: '/src/hello #.mbt',
      });
    }
  }

  async cloudRequest(route) {
    const url = new URL(route.request().url());
    const match = url.pathname.match(/^\/v1\/sessions\/([^/]+)\/files(\/content|\/index|\/commit)?$/);
    if (!match) return super.cloudRequest(route);
    const headers = { 'Access-Control-Allow-Origin': authOrigin, 'Access-Control-Allow-Headers': 'Authorization, Content-Type, If-None-Match', 'Access-Control-Allow-Methods': 'GET, HEAD, POST, OPTIONS', 'Access-Control-Expose-Headers': 'ETag', 'Cache-Control': 'no-store' };
    const method = route.request().method();
    if (method === 'OPTIONS') return route.fulfill({ status: 204, headers });
    const session = decodeURIComponent(match[1]);
    const path = url.searchParams.get('path') || '';
    const contentPath = match[2] === '/content';
    const head = contentPath && method === 'HEAD';
    const content = contentPath && method === 'GET';
    const index = match[2] === '/index';
    const request = { session, path, method, content, head, index, headers: await route.request().allHeaders() };
    this.fileRequests.push(request);
    if (match[2] === '/commit' && method === 'POST') {
      const changes = route.request().postDataJSON();
      const items = changes.map(change => this.contents.get(`${session}:${change.path}`));
      if (items.some((item, i) => (item ? contentETag(item) : null) !== changes[i].expected_sig)) return route.fulfill({ status: 412, headers });
      items.forEach((item, i) => {
        if (!item) {
          item = items[i] = { kind: 'content', absolute: '/' + changes[i].path };
          this.contents.set(`${session}:${changes[i].path}`, item);
        }
        if (item.kind === 'content') item.content = Buffer.from(changes[i].data_base64, 'base64').toString();
        else item.data_base64 = changes[i].data_base64;
        item.sig = createHash('sha256').update(Buffer.from(changes[i].data_base64, 'base64')).digest('hex');
      });
      return route.fulfill({ headers, json: items.map(contentETag) });
    }
    let body;
    if (index) {
      body = { files: this.indexes.get(session) || [] };
    } else if (contentPath) {
      body = this.contents.get(`${session}:${path}`);
      if (!body) return route.fulfill({ status: 404, headers });
      if (body?.kind === 'content' && Buffer.byteLength(body.content) > 1024 * 1024 && url.searchParams.get('allow_large') !== 'true') {
        body = { kind: 'oversized' };
      }
    } else {
      body = { entries: this.directories.get(`${session}:${path}`) || [] };
    }
    let status = 200;
    if (contentPath && ['content', 'binary_content'].includes(body?.kind)) {
      headers.ETag = contentETag(body);
      if (head && request.headers['if-none-match'] === headers.ETag) status = 304;
    }
    request.status = status;
    return route.fulfill({ status, headers, contentType: 'application/json', ...(head ? {} : { body: JSON.stringify(body) }) });
  }
}

const tree = page => page.locator('#workspace-file-tree');
const downloadButton = page => page.locator('.viewer-breadcrumb button[aria-busy]');
const file = (page, name) => tree(page).getByRole('treeitem', { name, exact: true });
const source = page => page.locator('#viewer-host');

async function openFiles(page, cloud) {
  await cloud.open();
  await page.locator('.right-panel-toggle').click();
  const launcher = page.locator('.dock-launcher');
  await launcher.getByRole('button', { name: /^Files / }).click();
  await expect(tree(page).getByRole('treeitem').first()).toBeVisible();
}

async function showTree(page) {
  const toggle = page.getByRole('button', { name: 'Show file tree', exact: true });
  if (await toggle.isVisible()) await toggle.click();
}

function fileHostRequests(cloud) {
  return [...cloud.hostRequests, ...cloud.device.requests].filter(request =>
    /^(fs\.|lsp\.|git\.|moon\.|file\.|host\.open_path$)/.test(request.method));
}

async function expectFileValidation(page, session, path, action, status = 304) {
  const reply = page.waitForResponse(response => {
    const url = new URL(response.url());
    return response.request().method() === 'HEAD'
      && url.pathname === `/v1/sessions/${session}/files/content`
      && url.searchParams.get('path') === path;
  });
  await action();
  const response = await reply;
  // HEAD is complete when its headers arrive; there is no response body.
  expect(response.status()).toBe(status);
  expect(new URL(response.url()).searchParams.get('allow_large')).toBe('true');
  const validator = response.request().headers()['if-none-match'];
  expect(validator).toMatch(/^W\/"content-v1-[a-f0-9]{64}"$/);
  if (status === 304) expect(response.headers().etag).toBe(validator);
}

test('Cloud HTML Preview uses account HTTP from both entry points on Web', async ({ page, context }) => {
  const cloud = new CloudFilesHarness(page);
  const name = 'demo #.HTML';
  const path = `pages/${name}`;
  cloud.directories.set(`${sessionA}:`, [{ name: 'pages', is_dir: true }]);
  cloud.directories.set(`${sessionA}:pages`, [{ name, is_dir: false }]);
  cloud.contents.set(`${sessionA}:${path}`, { kind: 'content', content: '<h1>Cloud HTML</h1>', sig: 'html-v1', absolute: `/${path}` });
  await cloud.install();
  const requests = [];
  let status = 500;
  let preview = 0;
  const stylesheets = [];
  await page.route(`${cloudOrigin}/v1/sessions/*/previews`, async route => {
    const headers = { 'Access-Control-Allow-Origin': authOrigin, 'Access-Control-Allow-Headers': 'Authorization, Content-Type', 'Access-Control-Allow-Methods': 'POST, OPTIONS' };
    if (route.request().method() === 'OPTIONS') return route.fulfill({ status: 204, headers });
    requests.push({ method: route.request().method(), url: route.request().url(), body: route.request().postDataJSON(), headers: await route.request().allHeaders() });
    const url = `https://preview.example.test/token-${++preview}/pages/${encodeURIComponent(name)}`;
    return route.fulfill({ status, headers, json: status === 201 ? { url } : { error: 'preview failed' } });
  });
  await context.route('https://preview.example.test/**', route => {
    const url = new URL(route.request().url());
    if (url.pathname.endsWith('/style.css')) {
      stylesheets.push(url.pathname);
      return route.fulfill({ contentType: 'text/css', body: '' });
    }
    if (url.pathname.endsWith('/data.json')) return route.fulfill({ json: { value: 'Relative JSON loaded' } });
    if (url.pathname.includes('/token-2/')) return route.fulfill({ status: 410, contentType: 'text/html', body: 'Preview expired' });
    return route.fulfill({ contentType: 'text/html', body: '<link rel="stylesheet" href="../style.css"><h1>Cloud HTML</h1><button onclick="fetch(\'../data.json\').then(r=>r.json()).then(data=>document.querySelector(\'output\').textContent=data.value)">Load JSON</button><output></output>' });
  });
  await cloud.goto(); await openFiles(page, cloud);
  await file(page, 'pages').click();
  await file(page, name).click({ button: 'right' });
  await page.getByRole('menuitem', { name: 'Preview', exact: true }).click();
  await expect(page.locator('.notification')).toContainText('Cloud answered HTTP 500');
  status = 201;
  await page.locator('.notification').click();
  await file(page, name).click({ button: 'right' });
  const popup = page.waitForEvent('popup');
  await page.getByRole('menuitem', { name: 'Preview', exact: true }).click();
  const expired = await popup;
  await expect(expired.getByText('Preview expired', { exact: true })).toBeVisible();
  await expired.close();
  await file(page, name).click();
  await expect(source(page)).toContainText('<h1>Cloud HTML</h1>');
  const toolbar = page.locator('.viewer-breadcrumb');
  await expect(toolbar.getByRole('button', { name: 'Preview', exact: true })).toBeVisible();
  const nextPopup = page.waitForEvent('popup');
  await toolbar.getByRole('button', { name: 'Preview', exact: true }).click();
  const opened = await nextPopup;
  await expect.poll(() => stylesheets).toContain('/token-3/style.css');
  await opened.getByRole('button', { name: 'Load JSON', exact: true }).click();
  await expect(opened.locator('output')).toHaveText('Relative JSON loaded');
  await opened.close();
  expect(requests).toHaveLength(3);
  for (const request of requests) {
    expect(request.method).toBe('POST');
    expect(request.url).toBe(`${cloudOrigin}/v1/sessions/${sessionA}/previews`);
    expect(request.headers.authorization).toBe('Bearer ts_fixture-123');
    expect(request.body).toEqual({ path });
  }
  expect(fileHostRequests(cloud)).toEqual([]);
});

test('Cloud file links and mentions reuse source previews and the composer envelope', async ({ page }) => {
  const cloud = new CloudFilesHarness(page);
  cloud.indexes.set(sessionA, ['src/index.html']);
  cloud.directories.set(`${sessionA}:`, [{ name: 'src', is_dir: true }, { name: '.git', is_dir: true }]);
  cloud.directories.set(`${sessionA}:src`, [{ name: 'index.html', is_dir: false }]);
  cloud.contents.set(`${sessionA}:src/index.html`, {
    kind: 'content', content: '<h1>Cloud source</h1>', sig: 'html', absolute: '/src/index.html',
  });
  cloud.histories.set(sessionA, { messages: [{
    task_id: 'initial', kind: 'assistant_message', created_at: 100,
    data: { content: '[Open HTML](src/index.html)\n\n```openseek-file\nsrc/index.html\n```' },
  }], generating: false });
  await cloud.install(); await cloud.goto(); await cloud.open();
  expect(cloud.fileRequests).toEqual([]);
  await page.getByRole('button', { name: 'Open HTML', exact: true }).click();
  await expect(source(page)).toContainText('<h1>Cloud source</h1>');
  await expect(source(page).locator('h1')).toHaveCount(0);
  await page.locator('.workspace-file-card').click();
  await expect(source(page)).toContainText('<h1>Cloud source</h1>');
  await expect(page.locator('#composer-attach')).toBeVisible();
  const input = page.locator('#task');
  const directories = () => cloud.fileRequests.filter(request => !request.content && !request.head && !request.index);
  const indexes = () => cloud.fileRequests.filter(request => request.index);
  await input.fill('@index');
  await expect(page.locator('.completion-item .completion-label')).toHaveText(['index.html']);
  // Activating recursive watching reconciles the initial scan across the handoff.
  await expect.poll(() => indexes().length).toBe(2);
  const directoryReads = directories().length;
  await input.fill('@src/index');
  await expect(page.locator('.completion-item .completion-label')).toHaveText(['index.html']);
  expect(indexes()).toHaveLength(2);
  expect(directories()).toHaveLength(directoryReads);
  await input.press('Enter');
  const chip = page.locator('.composer .mention-chip');
  await expect(chip).toContainText('index.html');
  await chip.locator('.mention-jump').click();
  await expect(source(page)).toContainText('<h1>Cloud source</h1>');
  await showTree(page);
  const directory = file(page, 'src');
  await expect(directory).toBeVisible();
  if (await directory.getAttribute('aria-expanded') !== 'true') await directory.click();
  await expect(file(page, 'index.html')).toBeVisible();
  expect(directories().map(request => request.path)).toEqual(expect.arrayContaining(['', 'src']));
  expect(indexes()).toHaveLength(2);
  await input.fill('Update the heading');
  await page.locator('#send').click();
  await expect.poll(() => cloud.postCount).toBe(1);
  const request = cloud.requests.find(request => request.method === 'POST' && request.path.endsWith('/commands'));
  expect(JSON.parse(request.body).command.content).toBe('Update the heading\n\n<user_mentions>\n<file path="src/index.html"/>\n</user_mentions>');
  await expect(page.locator('#transcript')).toContainText('calculation complete');
  await expect(page.locator('#stop')).toHaveCount(0);
  await expect(input).toHaveValue('');
  // Wait for the post-send history record before recalling its prompt.
  await expect(page.locator('#transcript').getByText('Update the heading', { exact: true })).toBeVisible();
  await input.press('ArrowUp');
  await expect(input).toHaveValue('Update the heading');
  await expect(chip).toContainText('index.html');
  await expect.poll(() => indexes().length).toBe(3);
  expect(fileHostRequests(cloud)).toEqual([]);
});

test('Cloud saves pending edits with the PDF and updates the record on undo', async ({ page }) => {
  const cloud = new CloudFilesHarness(page);
  const name = 'report.pdf';
  const document = { kind: 'binary_content', ...pagedPdf(1) };
  cloud.directories.set(`${sessionA}:`, [{ name, is_dir: false }]);
  cloud.contents.set(`${sessionA}:${name}`, document);
  await cloud.install(); await cloud.goto(); await openFiles(page, cloud);
  await file(page, name).click();
  await page.getByTestId('pdf-edit-toggle').click();
  const original = 'Document page 1';
  await page.getByTitle(original, { exact: true }).click();
  const editor = page.locator('[data-pdf-edit-input]');
  await editor.fill('New title');
  await editor.press('Enter');
  await expect(page.getByTitle('New title', { exact: true })).toBeVisible();
  const key = [...cloud.contents.keys()].find(key => key.startsWith(`${sessionA}:.openseek/agent-context/pdf-edits/`));
  const rows = () => cloud.contents.get(key).content.trim().split('\n').map(line => JSON.parse(line));
  expect(rows()).toMatchObject([
    { pdf: name, count: 1, sha256: createHash('sha256').update(Buffer.from(document.data_base64, 'base64')).digest('hex') },
    { original, updated: 'New title' },
  ]);
  await page.getByTestId('pdf-undo').click();
  await expect(page.getByTitle(original, { exact: true })).toBeVisible();
  expect(rows()).toMatchObject([{ count: 0 }]);
  await page.getByTestId('pdf-redo').click();
  await expect(page.getByTitle('New title', { exact: true })).toBeVisible();
  expect(rows()).toMatchObject([{ count: 1 }, { original, updated: 'New title' }]);
});

test('Cloud PDF edits preview locally, save the rendered bytes and retain conflicting drafts', async ({ page }) => {
  const cloud = new CloudFilesHarness(page);
  const name = 'report.pdf';
  const originalTitle = 'Document page 1';
  const typst = title => `= ${title}\n// ${'x'.repeat(1024 * 1024)}`;
  const source = { kind: 'content', content: typst(originalTitle), sig: 'typ', absolute: '/report.typ' };
  const expectSource = title => expect(contentETag(source)).toBe(contentETag({ content: typst(title) }));
  cloud.contents.set(`${sessionA}:report.typ`, source);
  const document = { kind: 'binary_content', ...pagedPdf(1, false, {
    version: 1,
    files: [{ path: 'report.typ', sha256: createHash('sha256').update(source.content).digest('hex') }],
    sources: [{ file: 0, start: 2, end: 2 + originalTitle.length }],
    pages: [{ width: 612, height: 792, regions: [{ source: 0, x: 50, y: 50, width: 240, height: 34 }] }],
  }) };
  const original = document.data_base64;
  cloud.directories.set(`${sessionA}:`, [{ name, is_dir: false }]);
  cloud.contents.set(`${sessionA}:${name}`, document);
  await cloud.install(); await cloud.goto(); await openFiles(page, cloud);
  await file(page, name).click();
  await page.getByTestId('pdf-edit-toggle').click();
  await page.getByTitle(originalTitle, { exact: true }).click();
  const editor = page.locator('[data-pdf-edit-input]');
  const writes = () => cloud.fileRequests.filter(r => r.method === 'POST');
  const updated = '云端修改';
  await editor.fill(updated);
  await expect(page.getByTestId('pdf-edit-preview')).toBeVisible();
  expect(writes()).toHaveLength(0);
  await editor.press('Enter');
  await expect(page.getByTitle(updated, { exact: true })).toBeVisible();
  expect(writes()).toHaveLength(1);
  expect(writes()[0].headers).toMatchObject({
    authorization: 'Bearer ts_fixture-123',
    'content-type': 'application/json',
  });
  await expect(page.locator('#openseek-office-surface')).toContainText(updated);
  expect(document.data_base64).not.toEqual(original);
  expectSource(updated);
  await page.getByTestId('pdf-undo').click();
  await expect(page.getByTitle(originalTitle, { exact: true })).toBeVisible();
  expect(document.data_base64).toEqual(original);
  expectSource(originalTitle);
  await page.getByTestId('pdf-redo').click();
  await expect(page.getByTitle(updated, { exact: true })).toBeVisible();

  expectSource(updated);
  // Keep the same tab open so the restored version is in its undo history.
  await page.getByTitle(updated, { exact: true }).click();
  // Another client replaces the file after the editor inspected its version.
  document.data_base64 = original;
  await editor.fill('Keep my changes');
  await editor.press('Enter');
  await page.locator('#pdf-recovery-toggle').click();
  await expect(page.getByTestId('pdf-recovery')).toContainText('Keep my changes');
  expectSource(updated);
  expect(document.data_base64).toEqual(original);
  await expect(page.locator('#openseek-office-surface')).toContainText(originalTitle);
  expect(fileHostRequests(cloud)).toEqual([]);
});

test('Cloud keeps Office and PDF previews in existing tabs and unsupported binaries explicit', async ({ page }) => {
  const cloud = new CloudFilesHarness(page);
  const office = cloud.device.officeFiles;
  const names = ['report.docx', 'book1.xlsx', 'report.pdf', 'image.png', 'large.txt'];
  cloud.directories.set(`${sessionA}:`, names.map(name => ({ name, is_dir: false })));
  for (const name of names.slice(0, 3)) cloud.contents.set(`${sessionA}:${name}`, { kind: 'binary_content', ...office[`docs/${name}`] });
  cloud.contents.set(`${sessionA}:image.png`, { kind: 'binary_content', data_base64: 'AA==', media_type: 'image/png', sig: 'image' });
  cloud.contents.set(`${sessionA}:large.txt`, { kind: 'oversized' });
  await cloud.install(); await cloud.goto(); await openFiles(page, cloud);
  await file(page, 'report.docx').click();
  await expect(page.locator('.word-page')).toBeVisible();
  const wordPage = await page.locator('.word-page').elementHandle();
  const wordReads = cloud.fileRequests.filter(request => request.content && request.path === 'report.docx').length;
  await expectFileValidation(page, sessionA, 'report.docx', () => page.evaluate(session => window.cloudInvalidateFiles(session), sessionA));
  expect(await wordPage.evaluate(element => element.isConnected)).toBe(true);
  await cloud.open(sessionB);
  await expectFileValidation(page, sessionA, 'report.docx', () => cloud.open(sessionA));
  await expect(page.locator('.word-page')).toBeVisible();
  expect(cloud.fileRequests.filter(request => request.content && request.path === 'report.docx')).toHaveLength(wordReads);
  await showTree(page); await file(page, 'book1.xlsx').click();
  await expect(page.locator('.sheet-document table').first()).toBeVisible();
  await showTree(page); await file(page, 'report.pdf').click();
  await expect(page.locator('#openseek-office-surface')).toHaveAttribute('data-pdf-painted', 'true');
  const pdfCanvas = await page.locator('.pdfViewer canvas').first().elementHandle();
  const pdfReads = cloud.fileRequests.filter(request => request.content && request.path === 'report.pdf').length;
  await expectFileValidation(page, sessionA, 'report.pdf', () => page.evaluate(session => window.cloudInvalidateFiles(session), sessionA));
  expect(await pdfCanvas.evaluate(element => element.isConnected)).toBe(true);
  await cloud.open(sessionB);
  await expectFileValidation(page, sessionA, 'report.pdf', () => cloud.open(sessionA));
  await expect(page.locator('#openseek-office-surface')).toHaveAttribute('data-pdf-painted', 'true');
  expect(cloud.fileRequests.filter(request => request.content && request.path === 'report.pdf')).toHaveLength(pdfReads);
  await expect(page.getByRole('button', { name: 'Capture region', exact: true })).toBeEnabled();
  const bounds = await page.locator('.pdfViewer canvas').first().boundingBox();
  await page.getByRole('button', { name: 'Capture region', exact: true }).click();
  await expect(page.locator('.pdf-region-capture')).toBeVisible();
  await page.mouse.move(bounds.x + 30, bounds.y + 30); await page.mouse.down();
  await page.mouse.move(bounds.x + 210, bounds.y + 120, { steps: 8 }); await page.mouse.up();
  const capture = page.locator('.pdf-capture-feedback');
  await expect(capture.locator('textarea')).toBeVisible();
  await capture.locator('textarea').press('Escape');
  await expect(capture).toBeHidden();
  await showTree(page); await file(page, 'image.png').click();
  const notice = page.locator('.viewer-notice');
  await expect(notice).toBeVisible();
  const binaryNotice = await notice.textContent();
  await file(page, 'large.txt').click();
  await expect(notice).not.toHaveText(binaryNotice);
  await expect(notice).toBeVisible();
  await expect(downloadButton(page)).toBeEnabled();
  expect(fileHostRequests(cloud)).toEqual([]);
});

test('Cloud Quick Open finds files and workspace symbols without a host and attaches symbol mentions', async ({ page }) => {
  const cloud = new CloudFilesHarness(page);
  await cloud.install();
  const queries = [];
  await page.route(`${cloudOrigin}/v1/sessions/${sessionA}/moonide/workspace-symbols`, async route => {
    const body = route.request().postDataJSON();
    queries.push(body);
    expect((await route.request().allHeaders()).authorization).toBe('Bearer ts_fixture-123');
    return route.fulfill({ json: { symbols: [{
      name: 'hello', kind: 12, path: 'src/hello #.mbt',
      range: { start: { line: 1, col: 3 }, end: { line: 1, col: 8 } },
    }] } });
  });
  await page.goto(`${authOrigin}/cloud`);
  await expect(page.locator('#task')).toBeEnabled();
  await cloud.open();
  const palette = page.locator('#quick-open-dialog');
  await page.keyboard.press('ControlOrMeta+p');
  const query = palette.getByRole('combobox');
  await expect(query).toBeFocused();
  const shortcuts = (await query.getAttribute('aria-keyshortcuts')).split(/\s+/);
  expect(shortcuts).toEqual(expect.arrayContaining(['Meta+P', 'Control+P', 'Meta+T', 'Control+T']));
  await query.fill('hello');
  await expect(palette.getByRole('option')).toContainText(['hello #.mbt']);
  await query.press('Enter');
  await expect(palette).toBeHidden();
  await expect(source(page)).toContainText('"Cloud text"');
  // The pick opened the panel; reconciling it must not read the file again.
  expect(cloud.fileRequests.filter(request => request.content && request.path === 'src/hello #.mbt')).toHaveLength(1);
  expect(cloud.fileRequests.some(request => request.index && request.session === sessionA)).toBe(true);

  // Cloud workspace symbols open declarations and attach composer mentions.
  await page.keyboard.press('ControlOrMeta+t');
  await expect(palette.getByRole('option')).toContainText('src/hello #.mbt:2');
  await query.fill('#hell');
  await expect.poll(() => queries).toContainEqual({ query: 'hell' });
  await palette.getByRole('option').click();
  // The file is already visible while the modal still owns keyboard input.
  await expect(palette).toBeHidden();
  await expect(source(page)).toContainText('Cloud text');

  await page.locator('#task').fill('Explain #hello');
  await page.locator('.completion-item').filter({ hasText: 'hello' }).click();
  await expect(page.locator('.composer .mention-chip')).toContainText('hello');
  await page.locator('#send').click();
  await expect.poll(() => cloud.postCount).toBe(1);
  const command = JSON.parse(cloud.requests.find(r => r.method === 'POST' && r.path.endsWith('/commands')).body).command;
  expect(command.content).toContain('src/hello #.mbt');
  expect(queries).toEqual([{ query: '' }, { query: 'hell' }, { query: 'hello' }]);
  expect(cloud.device.requests.filter(r => r.method === 'lsp.workspace_symbols')).toEqual([]);
  expect(fileHostRequests(cloud)).toEqual([]);
});
