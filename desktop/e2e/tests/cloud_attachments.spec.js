import { test, expect } from './support/test.js';
import { readFileSync } from 'node:fs';
import { CloudHarness, sessionA, sessionC } from './support/cloud_harness.js';

const bytes = readFileSync(new URL('../../../deepseek/client/testdata/two-colors.png', import.meta.url));
const png = bytes.toString('base64');
const image = { name: 'two-colors.png', mimeType: 'image/png', buffer: bytes };
const markdown = { name: 'notes.md', mimeType: 'text/markdown', buffer: Buffer.from('# Notes\nfixture') };
const document = { name: 'report.pdf', mimeType: 'application/pdf', buffer: Buffer.from('%PDF-1.7\nfixture') };

class AttachmentHarness extends CloudHarness {
  constructor(page, options) {
    super(page, options);
    this.imports = [];
    this.prepares = [];
  }

  async cloudRequest(route) {
    const request = route.request();
    const path = new URL(request.url()).pathname;
    const match = path.match(/^\/v1\/sessions\/([^/]+)\/files\/(prepare|import)$/);
    if (/^\/v1\/sessions\/[^/]+\/files(\/index)?$/.test(path)) {
      const headers = { 'Access-Control-Allow-Origin': this.authOrigin, 'Access-Control-Allow-Headers': 'Authorization, Content-Type', 'Access-Control-Allow-Methods': 'GET, OPTIONS' };
      if (request.method() === 'OPTIONS') return route.fulfill({ status: 204, headers });
      return route.fulfill({ headers, json: path.endsWith('/index') ? { files: [] } : { entries: [] } });
    }
    if (!match) return super.cloudRequest(route);
    const headers = { 'Access-Control-Allow-Origin': this.authOrigin, 'Access-Control-Allow-Headers': 'Authorization, Content-Type', 'Access-Control-Allow-Methods': 'POST, OPTIONS' };
    if (request.method() === 'OPTIONS') return route.fulfill({ status: 204, headers });
    const body = request.postDataJSON();
    expect(Object.keys(body)).toEqual(['source']);
    expect(body.source.kind).toBe('bytes');
    const record = { session: match[1], source: body.source, headers: await request.allHeaders() };
    this.requests.push({ side: 'cloud', method: request.method(), path, body: request.postData() });
    const json = (body, status = 200) => route.fulfill({ status, headers, contentType: 'application/json', body: JSON.stringify(body) });
    if (match[2] === 'prepare') {
      this.prepares.push(record);
      return json({ kind: 'upload_required', name: body.source.name });
    }
    this.imports.push(record);
    return json({ path: `.openseek/attachments/fixture-${this.imports.length}/${body.source.name}` });
  }
}

async function select(page, files) {
  const chooser = page.waitForEvent('filechooser');
  await page.locator('#composer-attach').click();
  await (await chooser).setFiles(files);
}

const creations = cloud => cloud.requests.filter(request => request.path === '/v1/sessions' && request.method === 'POST');
const messages = cloud => cloud.requests.filter(request => request.path.endsWith('/commands') && request.method === 'POST');

test('an existing Cloud session previews local data without uploading or creating a session', async ({ page }) => {
  const cloud = new AttachmentHarness(page);
  await cloud.install(); await cloud.goto(); await cloud.open(sessionA);
  await select(page, [image, markdown]);
  const chips = page.locator('.composer .mention-chip');
  await chips.filter({ hasText: image.name }).locator('.mention-remove').click();
  await chips.filter({ hasText: markdown.name }).locator('.mention-jump').click();
  await expect(page.locator('#markdown-viewer-host')).toContainText('fixture');
  expect(cloud.prepares).toEqual([]);
  expect(cloud.imports).toEqual([]);
  await page.locator('#send').click();
  await expect.poll(() => messages(cloud).length).toBe(1);
  expect(creations(cloud)).toHaveLength(0);
  expect(cloud.imports.map(upload => [upload.session, upload.source.name])).toEqual([[sessionA, markdown.name]]);
  expect(JSON.parse(messages(cloud)[0].body).command.content).toContain('.openseek/attachments/fixture-1/notes.md');
});

for (const rebuild of [false, true]) {
  const failure = rebuild ? 'a checkout rebuild' : 'a failed send';
  test(`retry after ${failure} imports the original attachment again`, async ({ page }) => {
    const cloud = new AttachmentHarness(page);
    const tree = { name: 'wt-1', base: 'abc', sessions: [sessionA], path: '/repo/.worktrees/wt-1', present: true };
    cloud.projects = [{ id: 'repo', name: 'Docs' }];
    cloud.sessionSettings.set(sessionA, { project_id: 'repo', worktree_id: tree.name });
    cloud.worktrees.set('repo', [tree]);
    const accept = cloud.promptCommand.bind(cloud);
    cloud.promptCommand = async (route, json) => {
      cloud.promptCommand = accept;
      if (!rebuild) return json({}, 503);
      tree.present = false;
      return json({ error: 'worktree_unavailable' }, 409);
    };
    await cloud.install(); await cloud.goto(); await cloud.open(sessionA);
    await select(page, [markdown]);
    const send = page.locator('#send');
    await send.click();
    await expect.poll(() => messages(cloud).length).toBe(1);
    if (rebuild) await page.locator('#conversation-rebuild-worktree').click();
    await expect(send).toBeEnabled();
    await send.click();
    await expect.poll(() => messages(cloud).length).toBe(2);
    expect(cloud.imports).toHaveLength(2);
    expect(cloud.imports[1].source).toEqual(cloud.imports[0].source);
    const retry = JSON.parse(messages(cloud)[1].body).command.content;
    expect(retry).toContain('.openseek/attachments/fixture-2/notes.md');
    expect(retry).not.toContain('.openseek/attachments/fixture-1/notes.md');
  });
}

test('blank Cloud keeps selected files and images in memory until first Send, then sends workspace file links', async ({ page }) => {
  const cloud = new AttachmentHarness(page);
  await cloud.install(); await cloud.goto(); await cloud.create();
  await select(page, [document, markdown, image]);
  await expect(page.locator('.composer .mention-chip')).toHaveCount(3);
  await page.locator('.composer .mention-chip').filter({ hasText: markdown.name }).locator('.mention-jump').click();
  await expect(page.locator('#markdown-viewer-host')).toContainText('fixture');
  expect(creations(cloud)).toHaveLength(0);
  expect(cloud.imports).toEqual([]);
  expect(cloud.prepares).toEqual([]);
  await page.locator('#task').fill('Inspect the attachments');
  await page.locator('#send').click();
  await expect.poll(() => messages(cloud).length).toBe(1);
  await expect(page.locator('#task')).toHaveValue('');
  expect(creations(cloud)).toHaveLength(1);
  expect(cloud.imports.map(upload => upload.session)).toEqual([sessionC, sessionC, sessionC]);
  expect(cloud.imports.map(upload => upload.source.name)).toEqual(['report.pdf', 'notes.md', 'two-colors.png']);
  expect(cloud.imports[2].source.data_base64).toBe(png);
  const content = JSON.parse(messages(cloud)[0].body).command.content;
  expect(typeof content).toBe('string');
  expect(content).toContain('.openseek/attachments/fixture-1/report.pdf');
  expect(content).toContain('.openseek/attachments/fixture-2/notes.md');
  expect(content).toContain('.openseek/attachments/fixture-3/two-colors.png');
  expect(content).toContain('Inspect the attachments');
  await expect(page.locator('.composer .mention-chip')).toHaveCount(0);
  await expect(page.locator('#transcript .mention-chip').filter({ hasText: 'notes.md' })).toBeVisible();
  await page.reload(); await cloud.open(sessionC);
  await expect(page.locator('#transcript .mention-chip').filter({ hasText: 'two-colors.png' })).toBeVisible();
  expect(cloud.imports.every(upload => /^Bearer ts_fixture-/.test(upload.headers.authorization))).toBe(true);
  expect(cloud.imports.every(upload => upload.headers.cookie === undefined)).toBe(true);
});
