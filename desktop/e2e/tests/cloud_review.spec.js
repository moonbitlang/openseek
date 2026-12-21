import { test, expect } from './support/test.js';
import { CloudHarness, authOrigin, sessionA, sessionB } from './support/cloud_harness.js';

class CloudReviewHarness extends CloudHarness {
  constructor(page) {
    super(page);
    this.reviewRequests = [];
    this.fileRevision = 1;
  }

  async cloudRequest(route) {
    const request = route.request();
    const url = new URL(request.url());
    const review = url.pathname.match(/^\/v1\/sessions\/([^/]+)\/review\/([^/]+)$/);
    const file = url.pathname.match(/^\/v1\/sessions\/([^/]+)\/files(?:\/(content|index))?$/);
    if (!review && !file) return super.cloudRequest(route);
    const headers = { 'Access-Control-Allow-Origin': authOrigin, 'Access-Control-Allow-Headers': 'Authorization, Content-Type, If-None-Match', 'Access-Control-Allow-Methods': 'GET, POST, OPTIONS', 'Access-Control-Expose-Headers': 'ETag', ETag: '"review-file-v1"' };
    if (request.method() === 'OPTIONS') return route.fulfill({ status: 204, headers });
    const json = (body, status = 200) => route.fulfill({ status, headers, contentType: 'application/json', body: JSON.stringify(body) });
    if (review) {
      const [, session, operation] = review;
      const body = request.postDataJSON();
      this.reviewRequests.push({ session, operation, body, method: request.method(), headers: await request.allHeaders() });
      const method = { changes: 'git.changes', 'original-file': 'git.original_file', history: 'git.history', 'commit-changes': 'git.commit_changes' }[operation];
      const reply = this.device.replyFor({ method, params: { ...body, session, workspace: '/workspace' } });
      if (operation === 'changes' || operation === 'history') reply.repository = true;
      if (operation === 'history') reply.snapshot.branch = 'codex/browser-fixture';
      return json(reply);
    }
    const path = url.searchParams.get('path') || '';
    if (file[2] === 'content') {
      headers.ETag = `"review-file-v${this.fileRevision}"`;
      if (request.method() === 'HEAD' && request.headers()['if-none-match'] === headers.ETag) return route.fulfill({ status: 304, headers });
      return json(this.device.readWorkingFile({ path }));
    }
    if (file[2] === 'index') return json({ files: Object.keys(this.device.workingFiles) });
    return json({ entries: path === '' ? [{ name: 'src', is_dir: true }] : [{ name: 'main.mbt', is_dir: false }, { name: 'lib.mbt', is_dir: false }] });
  }

  async openReview(session = sessionA) {
    await this.open(session);
    const shortcut = await this.page.evaluate(() =>
      navigator.platform.includes('Mac') ? 'Meta+Shift+F' : 'Control+Shift+F');
    await this.page.keyboard.press(shortcut);
    await this.page.locator('#explorer-changes-tab').click();
  }

}

const changedMain = page => page.locator('#review-changes-body [data-path="src/main.mbt"]');
const commitHistory = page => page.locator('#git-graph-body').getByRole('tree');
const diff = page => page.locator('#diff-editor-host');

test('Cloud review shares diff, selected-change context and feedback with the owning composer', async ({ page }) => {
  const cloud = new CloudReviewHarness(page);
  await cloud.install(); await cloud.goto(); await cloud.openReview();
  await expect(commitHistory(page)).toBeVisible();
  await changedMain(page).click();
  await page.getByRole('button', { name: 'Hide file tree', exact: true }).click();
  await page.locator('[data-diff-mode="line"]').click();
  await expect(diff(page)).toContainText('working tree');
  cloud.device.workingFiles['src/main.mbt'] = cloud.device.workingFiles['src/main.mbt'].replace('working tree', 'working tree refreshed');
  cloud.fileRevision++;
  await page.evaluate(session => window.cloudInvalidateFiles(session), sessionA);
  await expect(diff(page)).toContainText('working tree refreshed');
  const context = page.locator('[data-hunk-action="context"]:visible').first();
  const modified = diff(page).locator('.moonbit-diff-editor-modified');
  const changedLine = modified.locator('.view-line').filter({ hasText: 'working tree' }).first();
  const changes = page.locator('.composer-changes .changes-chip');
  await expect(context).toHaveAttribute('aria-pressed', 'false');
  await changedLine.hover();
  await context.click();
  await expect(changes).toBeVisible();
  await expect(context).toHaveAttribute('aria-pressed', 'true');
  await page.locator('#task').fill('Review these changes');
  await cloud.row(sessionB).click();
  await expect(changes).toHaveCount(0);
  await cloud.row(sessionA).click();
  await expect(changes).toBeVisible();
  await expect(page.locator('#task')).toHaveValue('Review these changes');
  await page.locator('.composer-changes .mention-remove').click();
  await expect(context).toHaveAttribute('aria-pressed', 'false');
  await changedLine.hover();
  await context.click();
  await expect(context).toHaveAttribute('aria-pressed', 'true');
  await changedLine.hover();
  await modified.locator('.agent-feedback-glyph.line-hover').click();
  const feedback = modified.getByRole('textbox', { name: 'Feedback', exact: true });
  await feedback.fill('Explain this change');
  await page.getByRole('checkbox', { name: 'Batch', exact: true }).check();
  await feedback.press('Enter');
  await expect(page.locator('.composer .mention-chip:not(.changes-chip)')).toContainText('main.mbt');
  const original = diff(page).locator('.moonbit-diff-editor-original');
  await original.locator('.view-line').filter({ hasText: 'baseline' }).first().hover();
  await original.locator('.agent-feedback-glyph.line-hover').click();
  const originalFeedback = original.getByRole('textbox', { name: 'Feedback', exact: true });
  await originalFeedback.fill('Keep the original intent');
  await page.getByRole('checkbox', { name: 'Batch', exact: true }).check();
  await originalFeedback.press('Enter');
  await expect(page.locator('.composer .mention-chip:not(.changes-chip)')).toHaveCount(2);
  await page.locator('#send').click();
  await expect.poll(() => cloud.postCount).toBe(1);
  const content = JSON.parse(cloud.requests.find(r => r.method === 'POST' && r.path.endsWith('/commands')).body).command.content;
  expect(content).toContain('<review_changes workspace="."');
  expect(content).toContain('<file path="src/main.mbt"');
  expect(content).toContain('working tree');
  expect(content).toContain('Explain this change');
  expect(content).toContain('Keep the original intent');
  expect(content).toContain('side="original"');
  for (const request of cloud.reviewRequests) {
    expect(request.method).toBe('POST');
    expect(request.headers.authorization).toBe('Bearer ts_fixture-123');
    expect(request.body).not.toHaveProperty('workspace');
    expect(request.body).not.toHaveProperty('session');
  }
  expect(cloud.device.requests.filter(r => /^git\.(changes|original_file|history|commit_changes)$/.test(r.method))).toEqual([]);
});
