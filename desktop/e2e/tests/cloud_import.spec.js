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

async function githubPicker(page, desktop, lastPage = 2) {
  const cloud = new CloudHarness(page, { desktop });
  await cloud.install();
  const repository = { full_name: 'octo/demo', owner: 'octo', owner_type: 'User', default_branch: 'main' };
  const pages = [];
  const next = Promise.withResolvers();
  await page.route('**/v1/me/github/repos?*', async route => {
    const number = Number(new URL(route.request().url()).searchParams.get('page'));
    pages.push(number);
    if (number === 2) await next.promise;
    const repos = number === lastPage ? [repository] : Array.from({ length: 100 }, (_, i) =>
      ({ ...repository, full_name: 'octo/repo-' + ((number - 1) * 100 + i) }));
    if (number === lastPage) {
      repos.push({ ...repository, owner: 'team', owner_type: 'Organization', full_name: 'team/demo' });
      repos.push({ ...repository, owner: 'alex', full_name: 'alex/demo' });
      repos.push({ ...repository, full_name: 'octo/repo-0' });
    }
    return route.fulfill({ json: {
      repos, connected: true, login: 'octo', has_more: number < lastPage,
      authorize_url: 'https://github.com/settings/connections/applications/example',
    } });
  });
  await page.route('**/v1/me/github/repos/octo/*/branches?*', route =>
    route.fulfill({ json: { branches: ['main', 'topic'], has_more: false } }));
  await cloud.goto();
  await page.getByRole('button', { name: 'Import from GitHub repository' }).click();
  const dialog = page.getByRole('dialog', { name: 'Import from GitHub repository' });
  await expect(dialog.getByRole('button', { name: 'octo/repo-0' })).toBeVisible();
  return { cloud, dialog, repository, pages, resume: next.resolve };
}

test('GitHub import loads every page without scrolling and preserves the selected branch', async ({ page }) => {
  const { dialog, pages, resume } = await githubPicker(page, false, 4);
  const first = dialog.getByRole('button', { name: 'octo/repo-0', exact: true });
  const branch = dialog.getByRole('combobox', { name: 'Branch' });
  try {
    await expect.poll(() => pages).toEqual([1, 2]);
    await first.click();
    await branch.selectOption('topic');
    await expect(dialog.getByRole('button', { name: 'Import', exact: true })).toBeEnabled();
  } finally {
    resume();
  }
  await expect(dialog.getByRole('button', { name: 'octo/demo' })).toBeVisible();
  await expect(first).toHaveAttribute('aria-pressed', 'true');
  await expect(branch).toHaveValue('topic');
  expect(pages).toEqual([1, 2, 3, 4]);
});

test('GitHub import filters by name and owner as later pages arrive', async ({ page }) => {
  const { dialog, pages, resume } = await githubPicker(page, false, 4);
  await dialog.getByRole('textbox', { name: 'Filter repositories' }).fill('demo');
  resume();
  await expect(dialog.getByRole('button', { name: 'octo/demo' })).toBeVisible();
  await dialog.getByRole('combobox', { name: 'Owner' }).selectOption('team');
  await expect(dialog.getByRole('button', { name: 'team/demo' })).toBeVisible();
  await expect(dialog.getByRole('button', { name: 'octo/demo' })).toHaveCount(0);
  await dialog.getByRole('combobox', { name: 'Owner' }).selectOption('alex');
  await expect(dialog.getByRole('button', { name: 'alex/demo' })).toBeVisible();
  expect(pages).toEqual([1, 2, 3, 4]);
});

test('Desktop GitHub import filters repositories, retries the selected branch and opens a chat', async ({ page }) => {
  const { cloud, dialog, repository, pages, resume } = await githubPicker(page, true);
  const filter = dialog.getByRole('textbox', { name: 'Filter repositories' });
  await filter.click();
  await page.keyboard.type('octo/d');
  try {
    await expect.poll(() => pages).toEqual([1, 2]);
    await page.keyboard.type('emo');
    await expect(filter).toHaveValue(repository.full_name);
    await expect(dialog.getByRole('button', { name: 'octo/repo-0' })).toHaveCount(0);
    await expect(dialog.getByText('No repositories found')).toHaveCount(0);
    await expect(dialog.getByRole('button', { name: 'Import', exact: true })).toBeDisabled();
  } finally {
    resume();
  }
  await dialog.getByRole('button', { name: repository.full_name }).click();
  await expect(dialog.getByRole('button', { name: repository.full_name })).toHaveAttribute('aria-pressed', 'true');
  await expect(dialog.getByRole('button', { name: 'Import', exact: true })).toBeEnabled();
  await dialog.getByRole('combobox', { name: 'Branch' }).selectOption('topic');
  const creates = () => cloud.requests.filter(r => r.method === 'POST' && r.path === '/v1/sessions').map(r => JSON.parse(r.body));
  expect(creates()).toHaveLength(0);
  let release;
  cloud.pauseCreate = new Promise(resolve => { release = resolve; });
  cloud.createStatus = 409;
  await dialog.getByRole('button', { name: 'Import', exact: true }).click();
  try {
    await expect.poll(() => creates().length).toBe(1);
    await expect(dialog.getByRole('button', { name: 'Cancel' })).toBeDisabled();
    await expect(dialog.getByRole('button', { name: 'Close', exact: true })).toBeHidden();
    await page.keyboard.press('Escape');
    await expect(dialog).toBeVisible();
  } finally {
    release();
  }
  await expect(dialog.getByRole('alert')).toContainText('Retry');
  await expect(dialog.getByRole('button', { name: 'Cancel' })).toBeEnabled();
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

test('GitHub import recovers a revoked grant and refreshes after returning from organization authorization', async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  const connector = { id: 'github-id', name: 'github', skill: 'github', source: 'github/mcp.json', auth: 'oauth', connected: true, error: null };
  const reply = { connectors: [connector], authorization: null, error: null };
  let connected = false;
  let orgAccess = false;
  await page.route('**/v1/me/connectors/list', route => route.fulfill({ json: reply }));
  await page.route('**/v1/me/connectors/connect', route => route.fulfill({
    json: { ...reply, authorization: { attempt: 'attempt', code: 'TEST-CODE', url: 'https://github.com/login/device' } },
  }));
  await page.route('**/v1/me/connectors/poll', route => {
    connected = true;
    return route.fulfill({ json: reply });
  });
  await page.route('**/v1/me/github/repos?*', route => route.fulfill({ json: {
    connected, login: 'octo', has_more: false, authorize_url: 'https://github.com/settings/connections/applications/example',
    repos: orgAccess ? [{ full_name: 'org/private', owner: 'org', owner_type: 'Organization', default_branch: 'main' }] : [],
  } }));
  await cloud.goto();
  await page.getByRole('button', { name: 'Import from GitHub repository' }).click();
  const dialog = page.getByRole('dialog', { name: 'Import from GitHub repository' });
  await expect(dialog.getByText('Not authorized', { exact: true })).toBeVisible();
  await dialog.getByRole('button', { name: 'Reconnect', exact: true }).click();
  await expect(dialog.getByRole('textbox', { name: 'Filter repositories' })).toBeVisible();
  orgAccess = true;
  for (const hidden of [true, false]) {
    await page.evaluate(hidden => {
      Object.defineProperty(document, 'hidden', { configurable: true, value: hidden });
      Object.defineProperty(document, 'visibilityState', { configurable: true, value: hidden ? 'hidden' : 'visible' });
      document.dispatchEvent(new Event('visibilitychange'));
    }, hidden);
  }
  await expect(dialog.getByRole('button', { name: 'org/private' })).toBeVisible();
});
