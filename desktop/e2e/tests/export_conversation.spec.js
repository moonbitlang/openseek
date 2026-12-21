import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

// Substitute only the native transport. The production dialog,
// typed codecs, clipboard effect and update loop run unchanged in Chromium.
class ExportHarness extends DesktopBrowserHarness {
  constructor(page) {
    super(page);
    this.accountSignedIn = true;
    this.userId = '123';
    this.hostShares = [];
    this.downloadReply = { opened: false };
    this.shareReply = {
      status: 'shared',
      url: 'http://shares.example.test/v1/shares/sh_test',
    };
    this.pendingShare = null;
    this.clientUploads = [];
    this.grantRequests = [];
  }

  async openDesktop({ browser = false } = {}) {
    await this.install();
    await this.page.route('**/v2/shares', route => {
      this.clientUploads.push(route.request().url());
      return route.abort('failed');
    });
    await this.page.route('**/v2/shares/upload-grants', async route => {
      this.grantRequests.push({ url: route.request().url(), headers: await route.request().allHeaders(), body: route.request().postDataJSON() });
      await route.fulfill({ status: 201, contentType: 'application/json', body: JSON.stringify({ upload_token: 'sug_fixture', expires_in: 600 }) });
    });
    if (!browser) {
      this.mockRpc({
        'session.export': () => this.downloadReply,
        'account.session': () => this.accountSignedIn
          ? { session: { token: `ts_fixture-${this.userId}`, user: { user_id: this.userId, login: `user-${this.userId}`, avatar_url: '' } } }
          : {},
        'auth.connect': () => {
          this.accountSignedIn = true;
          return { connected: false };
        },
      });
      await this.installNative();
    } else {
      await this.page.addInitScript(() => localStorage.setItem('seekmoon.account.v1', JSON.stringify({ token: 'ts_browser-account', user: { user_id: 'browser-account', login: 'browser-user', avatar_url: '' } })));
    }
    await this.page.goto('/index.html?device=device-a');
    await this.openSession();
  }

  async replyFor(request) {
    if (request.method === 'session.share' || request.method === 'fs.share_file') {
      this.hostShares.push(request.params);
      if (this.pendingShare) await this.pendingShare;
      return this.shareReply;
    }
    if (request.method === 'session.snapshot') {
      return { html: '<html>Frozen snapshot</html>', json: '{"snapshot":"frozen"}' };
    }
    return super.replyFor(request);
  }

  count(method) { return this.requests.filter(request => request.method === method).length; }

  async openExport() {
    await this.page.locator('main .topbar').getByRole('button', { name: 'Export', exact: true }).click();
    const dialog = this.page.locator('#conversation-export-dialog');
    await expect(dialog).toBeVisible();
    return dialog;
  }
}

test('export downloads locally without publishing, then share publishes once and copies the returned link', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  const app = new ExportHarness(page);
  let finish;
  app.pendingShare = new Promise(resolve => { finish = resolve; });
  await app.openDesktop();
  const dialog = await app.openExport();
  expect(app.count('session.export')).toBe(0);
  expect(app.hostShares.length).toBe(0);
  await dialog.getByRole('button', { name: 'Download', exact: true }).click();
  await expect.poll(() => app.count('session.export')).toBe(1);
  await expect(dialog.getByRole('button', { name: 'Download', exact: true })).toBeEnabled();
  await expect(dialog).toBeVisible(); // cancelling the native save is not an error
  expect(app.requests.find(request => request.method === 'session.export').params).toMatchObject({
    session: 'session-1', workspace: '/workspace', archived: false,
  });
  expect(app.hostShares.length).toBe(0);

  const share = dialog.getByRole('button', { name: 'Share', exact: true });
  await share.click();
  await expect(dialog.getByRole('progressbar')).toBeVisible();
  await expect(dialog.getByRole('button', { name: 'Download' })).toBeDisabled();
  await expect(dialog.locator('[data-slot="dialog-footer"] button:enabled')).toHaveCount(0);
  finish();
  const link = dialog.getByRole('textbox');
  await expect(link).toHaveValue(app.shareReply.url);
  await dialog.getByRole('button', { name: 'Copy share link' }).click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe(app.shareReply.url);
  await expect(share).toBeDisabled();
  expect(app.hostShares.length).toBe(1);
  expect(app.count('session.export')).toBe(1);
  // Downloading afterward keeps the completed link in the same dialog.
  await dialog.getByRole('button', { name: 'Download', exact: true }).click();
  await expect.poll(() => app.count('session.export')).toBe(2);
  await expect(dialog.getByRole('button', { name: 'Download', exact: true })).toBeEnabled();
  await expect(link).toHaveValue(app.shareReply.url);
  await expect(share).toBeDisabled();
});

test('browser Work sharing captures the selected host but publishes as the browser account', async ({ page }) => {
  const app = new ExportHarness(page);
  await app.openDesktop({ browser: true });
  const dialog = await app.openExport();
  await dialog.getByRole('button', { name: 'Share', exact: true }).click();
  await expect(dialog.getByRole('textbox', { name: 'Share link' })).toHaveValue(app.shareReply.url);
  expect(app.hostShares).toHaveLength(1);
  expect(app.grantRequests).toHaveLength(1);
  expect(new URL(app.grantRequests[0].url).origin).toBe(new URL(page.url()).origin);
  expect(app.grantRequests[0].headers.authorization).toBe('Bearer ts_browser-account');
  expect(app.grantRequests[0].body).toEqual({ device_id: 'device-a', idempotency_key: app.hostShares[0].idempotency_key });
  expect(app.hostShares[0].authorization).toEqual({ kind: 'upload_grant', upload_token: 'sug_fixture' });
  expect(JSON.stringify(app.hostShares[0])).not.toContain('ts_');
  expect(app.clientUploads).toEqual([]);
  expect(app.count('session.snapshot')).toBe(0);
  expect(app.count('account.session')).toBe(0);
  expect(app.count('auth.connect')).toBe(0);
  expect(app.count('auth.disconnect')).toBe(0);
  const download = page.waitForEvent('download');
  await dialog.getByRole('button', { name: 'Download', exact: true }).click();
  expect((await download).suggestedFilename()).toBe('conversation.html');
  expect(app.count('session.export')).toBe(0);
});

test('Local file share reuses account authority and stays pending across dismissal', async ({ page }) => {
  const app = new ExportHarness(page);
  app.accountSignedIn = false;
  app.directoryEntries['/workspace'] = [{ name: 'src', is_dir: true }, { name: 'artifact.bin', is_dir: false }];
  app.workingFiles['artifact.bin'] = 'original file';
  app.sessionEvents[1].item.payload.content += '\n\n[Artifact](./artifact.bin:7)';
  let finish;
  app.pendingShare = new Promise(resolve => { finish = resolve; });
  await app.openDesktop();
  await app.openReview();
  await page.getByRole('tab', { name: 'Files', exact: true }).click();
  const tree = page.getByRole('tree', { name: 'Workspace files', exact: true });
  await tree.getByRole('treeitem', { name: 'src', exact: true }).click({ button: 'right' });
  await expect(page.getByRole('menu', { name: 'Context menu', exact: true })).toBeVisible();
  await expect(page.getByRole('menuitem', { name: 'Share', exact: true })).toHaveCount(0);
  await page.getByRole('menu', { name: 'Context menu', exact: true }).press('Escape');
  const row = tree.getByRole('treeitem', { name: 'artifact.bin', exact: true });
  await row.click({ button: 'right' });
  await page.getByRole('menuitem', { name: 'Share', exact: true }).click();
  const dialog = page.locator('#file-share-dialog');
  await dialog.getByRole('button', { name: 'Sign in', exact: true }).click();
  await expect(dialog.getByRole('button', { name: 'Share', exact: true })).toBeEnabled();
  expect(app.count('auth.connect')).toBe(1);
  expect(app.count('fs.share_file')).toBe(0);
  await dialog.getByRole('button', { name: 'Share', exact: true }).click();
  await expect.poll(() => app.count('fs.share_file')).toBe(1);
  expect(app.hostShares[0]).toEqual({ source: { root: '/workspace', path: 'artifact.bin' }, idempotency_key: expect.any(String), authorization: { kind: 'local_account', user_id: '123' } });
  expect(app.requests.filter(request => request.method === 'fs.read_file' && request.params?.path.endsWith('artifact.bin'))).toEqual([]);
  await page.keyboard.press('Escape');
  await expect(dialog).toBeHidden();
  // A hidden file upload must not occupy the conversation export instance.
  const conversation = await app.openExport();
  await expect(conversation.getByRole('button', { name: 'Download', exact: true })).toBeEnabled();
  await conversation.getByRole('button', { name: 'Download', exact: true }).click();
  await expect.poll(() => app.count('session.export')).toBe(1);
  await expect(conversation.getByRole('button', { name: 'Download', exact: true })).toBeEnabled();
  await page.keyboard.press('Escape');
  await expect(conversation).toBeHidden();
  await row.click({ button: 'right' });
  await page.getByRole('menuitem', { name: 'Share', exact: true }).click();
  await expect(dialog.locator('[data-slot="dialog-footer"]').getByRole('button')).toBeDisabled();
  expect(app.count('fs.share_file')).toBe(1);
  finish(); app.pendingShare = null;
  await expect(dialog.getByRole('textbox', { name: 'Share link' })).toHaveValue(app.shareReply.url);
  await page.keyboard.press('Escape');
  await row.click();
  await page.locator('.viewer-breadcrumb').getByRole('button', { name: 'Share', exact: true }).click();
  await expect.poll(() => app.count('fs.share_file')).toBe(2);
  expect(app.hostShares[1].idempotency_key).not.toBe(app.hostShares[0].idempotency_key);
  expect(app.clientUploads).toEqual([]);
  expect(app.count('session.share')).toBe(0);
  await expect(dialog).toBeVisible();
  await expect(dialog.getByRole('textbox', { name: 'Share link' })).toHaveValue(app.shareReply.url);
  await page.keyboard.press('Escape');
  await expect(dialog).toBeHidden();
  await page.locator('#transcript').getByTitle(/artifact\.bin:7/).click({ button: 'right' });
  await expect(page.getByRole('menuitem', { name: 'Download to local', exact: true })).toHaveCount(0);
  await page.getByRole('menuitem', { name: 'Share', exact: true }).click();
  await expect.poll(() => app.count('fs.share_file')).toBe(3);
  expect(app.hostShares[2].source).toEqual({ root: '/workspace', path: 'artifact.bin' });
});
