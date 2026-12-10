import { test, expect } from './support/test.js';
import { CloudHarness, importedSession } from './support/cloud_harness.js';

const shareUrl = 'https://moonbit365.com/v1/shares/sh_fixture';
const exportJson = JSON.stringify({ '/api/sessions': '[]' });

async function setup(page) {
  const cloud = new CloudHarness(page);
  cloud.titles.set(importedSession, 'Imported chat');
  await cloud.install();
  await cloud.goto();
  await page.locator('aside .sidebar-tools').getByRole('button', { name: 'Import', exact: true }).click();
  const dialog = page.getByRole('dialog', { name: 'Import conversation', exact: true });
  await expect(dialog).toBeVisible();
  return { cloud, dialog };
}

const imports = cloud => cloud.requests.filter(request => request.path === '/v1/sessions/import');

async function expectOpened(page, cloud, dialog) {
  await expect(dialog).toBeHidden();
  await expect(cloud.row(importedSession)).toBeVisible();
  await expect(page.locator('main .topbar-title')).toHaveText('Imported chat');
  expect(cloud.hostRequests.filter(request => request.method === 'session.import')).toEqual([]);
}

test('share links and JSON files import into Cloud chats and open the new chat', async ({ page }) => {
  const { cloud, dialog } = await setup(page);
  await dialog.getByRole('textbox', { name: 'OpenSeek share link' }).fill(shareUrl);
  await dialog.getByRole('button', { name: 'Import link', exact: true }).click();
  await expectOpened(page, cloud, dialog);
  expect(imports(cloud)).toHaveLength(1);
  expect(imports(cloud)[0].method).toBe('POST');
  expect(imports(cloud)[0].headers.authorization).toBe('Bearer ts_fixture-123');
  expect(JSON.parse(imports(cloud)[0].body)).toEqual({ source: { kind: 'share', url: shareUrl } });

  await page.locator('aside .sidebar-tools').getByRole('button', { name: 'Import', exact: true }).click();
  await expect(dialog).toBeVisible();
  const chooser = page.waitForEvent('filechooser');
  await dialog.getByRole('button', { name: 'Import JSON file', exact: true }).click();
  await (await chooser).setFiles({ name: 'conversation.json', mimeType: 'application/json', buffer: Buffer.from(exportJson) });
  await expectOpened(page, cloud, dialog);
  expect(imports(cloud)).toHaveLength(2);
  expect(JSON.parse(imports(cloud)[1].body)).toEqual({ source: { kind: 'json', text: exportJson } });
});

test('GitHub import retries the selected branch and opens a chat without sending a prompt', async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  const repository = { full_name: 'octo/demo', owner: 'octo', owner_type: 'User', default_branch: 'main' };
  await page.route('**/v1/me/github/repos?*', route => {
    const first = new URL(route.request().url()).searchParams.get('page') === '1';
    return route.fulfill({ json: {
      repos: first ? [{ ...repository, full_name: 'octo/first' }] : [repository],
      connected: true, login: 'octo', has_more: first,
      authorize_url: 'https://github.com/settings/connections/applications/example',
    } });
  });
  await page.route('**/v1/me/github/repos/octo/demo/branches?*', route =>
    route.fulfill({ json: { branches: ['main', 'topic'], has_more: false } }));
  await cloud.goto();
  await page.getByRole('button', { name: 'Import from GitHub repository' }).click();
  const dialog = page.getByRole('dialog', { name: 'Import from GitHub repository' });
  const filter = dialog.getByRole('textbox', { name: 'Filter repositories' });
  await filter.fill(repository.full_name);
  await expect(dialog.getByRole('button', { name: repository.full_name })).toHaveCount(0);
  await expect(dialog.getByRole('button', { name: 'Import', exact: true })).toBeDisabled();
  await dialog.getByRole('button', { name: 'Load more' }).click();
  await dialog.getByRole('button', { name: repository.full_name }).click();
  await dialog.getByRole('combobox', { name: 'Branch' }).selectOption('topic');
  const creates = () => cloud.requests.filter(r => r.method === 'POST' && r.path === '/v1/sessions').map(r => JSON.parse(r.body));
  expect(creates()).toHaveLength(0);
  cloud.createStatus = 409;
  await dialog.getByRole('button', { name: 'Import', exact: true }).click();
  await expect(dialog.getByRole('alert')).toContainText('Retry');
  cloud.createStatus = 201;
  await dialog.getByRole('button', { name: 'Import', exact: true }).click();
  await expect(dialog).toBeHidden();
  await expect.poll(() => creates().length).toBe(2);
  expect(creates()[0].github_resource).toEqual({ repo: 'octo/demo', branch: 'topic' });
  expect(creates()[1].creation_id).toBe(creates()[0].creation_id);
  expect(cloud.requests.filter(r => r.path.endsWith('/commands'))).toHaveLength(0);
});

test('a disconnected GitHub account can authorize organizations and cannot select a repository', async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  const authorize = 'https://github.com/settings/connections/applications/example';
  await page.route('**/v1/me/github/repos?*', route => route.fulfill({
    json: { connected: false, repos: [], has_more: false, authorize_url: authorize },
  }));
  await cloud.goto();
  await page.getByRole('button', { name: 'Import from GitHub repository' }).click();
  const dialog = page.getByRole('dialog', { name: 'Import from GitHub repository' });
  const access = dialog.getByRole('link', { name: 'Manage organization access on GitHub' });
  await expect(access).toBeVisible();
  await expect(access).toHaveAttribute('href', authorize);
  await expect(dialog.getByRole('textbox')).toHaveCount(0);
  await expect(dialog.getByRole('button', { name: 'Import', exact: true })).toBeDisabled();
});
