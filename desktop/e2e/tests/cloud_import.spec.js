import { test, expect } from './support/test.js';
import { CloudHarness, importedSession, sessionC } from './support/cloud_harness.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { SshBrowserHarness } from './support/ssh_browser_harness.js';

const shareUrl = 'https://moonbit365.com/v1/shares/sh_fixture';
const exportJson = JSON.stringify({ '/api/sessions': '[]' });

async function openCloudImportDialog(page, cloud) {
  await cloud.create();
  await page.locator('#session-tray-project-trigger').click();
  await page.locator('.session-tray-popover').getByRole('button', { name: 'Import conversation', exact: true }).click();
  const dialog = page.locator('#session-import-dialog');
  await expect(dialog).toBeVisible();
  return dialog;
}

async function setup(page) {
  const cloud = new CloudHarness(page);
  cloud.titles.set(importedSession, 'Imported chat');
  await cloud.install();
  await cloud.goto();
  const dialog = await openCloudImportDialog(page, cloud);
  return { cloud, dialog };
}

const imports = cloud => cloud.requests.filter(request => request.path === '/v1/sessions/import');

async function expectOpened(page, cloud, dialog) {
  await expect(dialog).toBeHidden();
  await expect(cloud.row(importedSession)).toBeVisible();
  await expect(page.locator('main .topbar-title')).toHaveText('Imported chat');
  await expect(page.locator('.composer > .session-tray-bar')).toHaveCount(0);
  expect(cloud.hostRequests.filter(request => request.method === 'session.import')).toEqual([]);
}

test('share links and JSON files import into Cloud chats and open the new chat', async ({ page }) => {
  const { cloud, dialog } = await setup(page);
  await dialog.getByRole('textbox').fill(shareUrl);
  await dialog.getByRole('button', { name: 'Import link', exact: true }).click();
  await expectOpened(page, cloud, dialog);
  expect(imports(cloud)).toHaveLength(1);
  expect(imports(cloud)[0].method).toBe('POST');
  expect(imports(cloud)[0].headers.authorization).toBe('Bearer ts_fixture-123');
  expect(JSON.parse(imports(cloud)[0].body)).toEqual({ source: { kind: 'share', url: shareUrl } });

  await openCloudImportDialog(page, cloud);
  const chooser = page.waitForEvent('filechooser');
  await dialog.getByRole('button', { name: 'Import JSON file', exact: true }).click();
  await (await chooser).setFiles({ name: 'conversation.json', mimeType: 'application/json', buffer: Buffer.from(exportJson) });
  await expectOpened(page, cloud, dialog);
  expect(imports(cloud)).toHaveLength(2);
  expect(JSON.parse(imports(cloud)[1].body)).toEqual({ source: { kind: 'json', text: exportJson } });
});

test('New Session keeps GitHub navigation and local project search usable after resizing', async ({ page }) => {
  await page.setViewportSize({ width: 1280, height: 800 });
  const cloud = new CloudHarness(page, { desktop: true });
  await cloud.install();
  let releaseRepos;
  const reposGate = new Promise(resolve => { releaseRepos = resolve; });
  await page.route('**/v1/me/github/repos*', async route => {
    await reposGate;
    await route.fulfill({
      json: {
        connected: true,
        has_more: false,
        authorize_url: 'https://github.com/apps/moonbit365/installations/new',
        repos: Array.from({ length: 14 }, (_, i) => ({
          full_name: `moonbit-community/repo-${i + 1}`,
          owner: 'moonbit-community',
          owner_type: 'Organization',
          default_branch: 'main',
        })).concat({ full_name: 'example/repo-14', owner: 'example', owner_type: 'Organization', default_branch: 'main' }),
      },
    });
  });
  await cloud.goto();
  await cloud.create();
  await page.locator('#session-tray-project-trigger').click();
  const primary = page.locator('.session-tray-popover > .session-tray-pane:not(.session-tray-subpane)');
  await expect(primary).toBeVisible();
  const github = page.locator('#session-tray-import-github');
  const subpane = page.locator('#session-tray-github-pane');
  try {
    await github.hover();
    await expect(subpane).toBeVisible();
  } finally {
    releaseRepos();
  }
  const repo = subpane.getByRole('button', { name: 'moonbit-community/repo-14' });
  await expect(repo).toBeVisible();
  const search = page.locator('#session-tray-repo-search');
  await search.fill('repo-14');
  const other = subpane.getByRole('button', { name: 'example/repo-14', exact: true });
  await expect(other).toBeVisible();
  await subpane.locator('button[aria-expanded]').click();
  await subpane.getByRole('button', { name: 'moonbit-community', exact: true }).click();
  await expect(other).toBeHidden();
  await expect(subpane.getByText('moonbit-community/repo-1', { exact: true })).toBeHidden();
  await page.setViewportSize({ width: 560, height: 600 });
  await repo.click({ trial: true });
  await subpane.locator('.session-tray-subpane-back').click();
  await expect(subpane).toHaveCount(0);
  await expect(primary).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(primary).toHaveCount(0);

  await page.setViewportSize({ width: 720, height: 500 });
  await page.locator('#session-tray-env-trigger').click();
  await page.locator('.session-tray-popover').getByRole('button', { name: /^This computer/i }).click();
  await page.locator('#task').fill(Array.from({ length: 14 }, (_, i) => `Line ${i + 1}`).join('\n'));
  await page.locator('#session-tray-project-trigger').click();
  const searchInput = primary.getByRole('textbox');
  await expect(searchInput).toBeInViewport();
  await expect(page.locator('#session-tray-import-github')).toBeVisible();
  await searchInput.fill('workspace');
  await expect(searchInput).toHaveValue('workspace');
});

test('GitHub import opens a project before Send and reuses the checkout on a second selection', async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  const repo = 'example/core';
  const project = { id: 'core', name: repo };
  let finishImport;
  const checkout = new Promise(resolve => { finishImport = resolve; });
  const imports = [];
  await page.route('**/v1/me/github/repos*', route => route.fulfill({ json: {
    connected: true, authorize_url: 'https://github.com/', has_more: false, login: null, sso_url: null,
    repos: [{ full_name: repo, owner: 'example', owner_type: 'Organization', default_branch: 'main' }],
  }}));
  await page.route('**/v1/me/github/repos/example/core/branches*', route =>
    route.fulfill({ json: { branches: ['main', 'dev'], has_more: false } }));
  await page.route('**/v1/projects/github*', async route => {
    const request = route.request();
    if (request.method() === 'GET') {
      expect(new URL(request.url()).searchParams.get('repo')).toBe(repo);
      return route.fulfill({ json: cloud.projects[0] ?? null });
    }
    imports.push(request.postDataJSON());
    await checkout;
    cloud.projects = [project];
    cloud.worktreeProjects.add(project.id);
    return route.fulfill({ json: project });
  });
  await cloud.goto();
  const target = page.locator('#session-tray-project-trigger');
  const pane = page.locator('#session-tray-github-pane');
  const select = async () => {
    await target.click();
    await page.locator('#session-tray-import-github').hover();
    await pane.getByRole('button', { name: repo, exact: true }).click();
  };
  await select();
  await page.locator('#session-tray-github-back').click();
  expect(imports).toHaveLength(0);
  await pane.getByRole('button', { name: repo, exact: true }).click();
  await pane.getByRole('button', { name: 'dev', exact: true }).click();
  await page.locator('#session-tray-github-confirm').click();
  // Leaving the submenu only dismisses the picker. The confirmed checkout still owns its result.
  try {
    await expect.poll(() => imports.length).toBe(1);
    await page.locator('#session-tray-new-cloud-project').hover();
    await expect(pane).toBeHidden();
  } finally {
    finishImport();
  }
  await expect(target).toContainText(repo);
  await expect(page.locator('#session-tray-branch-trigger')).toBeVisible();
  const created = () => cloud.requests.filter(r => r.method === 'POST' && r.path === '/v1/sessions');
  await select();
  await expect(pane).toBeHidden();
  expect(imports).toEqual([{ repo, branch: 'dev' }]);
  expect(created()).toHaveLength(0);
  await page.locator('#task').fill('Inspect the project');
  await page.locator('#task').press('Enter');
  await expect(cloud.row(sessionC)).toBeVisible();
  expect(created()).toHaveLength(1);
  const body = JSON.parse(created()[0].body);
  expect(body.project_id).toBe(project.id);
  expect(body).not.toHaveProperty('github_resource');
});

for (const remote of [false, true]) {
  test(`GitHub imports and starts the first turn on ${remote ? 'SSH' : 'the local host'}`, async ({ page }) => {
    const app = remote ? new SshBrowserHarness(page) : new DesktopBrowserHarness(page);
    await app.install();
    const repo = 'example/core';
    const path = '/home/test/.openseek/github-projects/checkout/core';
    const access = 'https://github.com/settings/connections/applications/fixture';
    const github = {
      id: 'host:github', name: 'github', skill: 'github', source: 'github',
      auth: 'oauth', connected: false, error: null,
    };
    const device = { attempt: 'login', url: 'https://github.com/login/device', code: 'ABCD-EFGH' };
    const other = { ...github, id: 'other:github', source: 'other' };
    const connectorReply = authorization => ({ connectors: [other, github], authorization, error: null });
    app.mockRpc({
      'connectors.list': () => connectorReply(null),
      'connectors.connect': () => connectorReply(device),
      'connectors.poll': ({ params }) => {
        github.connected = params.id === github.id && params.attempt === device.attempt;
        return connectorReply(null);
      },
      'shell.open_external': {},
    });
    const imports = [];
    let releaseList;
    const catalog = new Promise(resolve => { releaseList = resolve; });
    const projects = () => app.projects().map(project =>
      project.id === path ? { ...project, name: repo } : project);
    app.onRpc('workspace.list', async (_, next) => {
      if (remote && app.workspaces.includes(path)) await catalog;
      return { ...next(), workspaces: projects() };
    });
    app.onRpc('github.import', async ({ params }) => {
      if (params.op === 'repositories') return { kind: 'repositories', data: {
        connected: github.connected, connector_id: github.id, has_more: false, partial: false, authorize_url: access,
        repos: github.connected ? [{ full_name: repo, owner: 'example', owner_type: 'Organization', default_branch: 'main' }] : [],
      }};
      if (params.op === 'branches') return { kind: 'branches', data: { branches: ['main', 'dev'], has_more: false } };
      imports.push(params);
      if (imports.length === 1) return { kind: 'failed', status: 502 };
      // Cover both orderings of the registry event and import reply.
      app.workspaces.push(path);
      if (!remote) await app.emitNative('openseek.workspace.changed', {
        workspaces: projects(),
      });
      return { kind: 'project', id: path, name: repo };
    });
    if (remote) {
      await app.goto();
      await app.openRemoteProject();
      await expect.poll(() => app.attempt).toBe(1);
      await app.sshEvent({ method: 'agent.connected', params: { protocol: app.hostProtocol } });
    } else {
      await app.installNative();
      await page.goto('/index.html');
    }
    const calls = () => remote
      ? app.requests.filter(r => r.method === 'ssh.request').map(r => r.params)
      : app.requests;
    const target = page.locator('#session-tray-project-trigger');
    await expect(page.locator('#task')).toBeEnabled();
    await target.click();
    await page.locator('#session-tray-import-github').hover();
    const pane = page.locator('#session-tray-github-pane');
    await pane.getByRole('button', { name: 'Connect', exact: true }).click();
    await expect.poll(() => app.requests.some(r => r.method === 'shell.open_external' && r.params.url === device.url)).toBe(true);
    await expect(pane.locator(`a[href="${access}"]`)).toBeVisible();
    expect(calls().filter(r => r.method.startsWith('connectors.')).map(r => r.method))
      .toEqual(expect.arrayContaining(['connectors.list', 'connectors.connect', 'connectors.poll']));
    if (remote) expect(app.requests.some(r => r.method.startsWith('connectors.'))).toBe(false);
    await pane.getByRole('button', { name: repo, exact: true }).click();
    await pane.getByRole('button', { name: 'dev', exact: true }).click();
    const confirm = page.locator('#session-tray-github-confirm');
    await confirm.click();
    await expect.poll(() => imports.length).toBe(1);
    await confirm.click();
    try {
      await expect(pane).toBeHidden();
      // The SSH reply beat the registry. Enter must not submit to the previous project.
      if (remote) await expect(page.locator('#task')).toBeDisabled();
    } finally {
      releaseList();
    }
    await expect(target).toContainText(repo);
    expect(imports).toEqual(Array(2).fill({ op: 'import', repo, branch: 'dev' }));
    expect(calls().some(r => r.method === 'agent.start')).toBe(false);
    await page.locator('#task').fill('Inspect the project');
    await page.locator('#task').press('Enter');
    await expect.poll(() => calls().find(r => r.method === 'agent.start')?.params.workspace).toBe(path);
    if (remote) expect(app.requests.some(r => r.method === 'github.import' || r.method === 'agent.start')).toBe(false);
  });
}
