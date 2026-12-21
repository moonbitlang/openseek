import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { SshBrowserHarness } from './support/ssh_browser_harness.js';
import { CloudHarness, sessionA } from './support/cloud_harness.js';

const group = '/home/test/.openseek/conversation/workspaces';

function host(app) {
  app.onRpc('workspace.list', (_, next) => ({ ...next(), conversation_workspace: group }));
  app.onRpc('conversation.workspace', () => ({
    workspace: group, directory: null, missing: false, shared: false,
  }));
}

for (const remote of [false, true]) {
  test(`No Project starts an independent conversation on ${remote ? 'SSH' : 'the local host'}`, async ({ page }) => {
    const app = remote ? new SshBrowserHarness(page) : new DesktopBrowserHarness(page);
    await app.install();
    host(app);
    if (!remote) {
      await app.installNative();
      await page.goto('/index.html');
    } else {
      await app.goto();
      await app.openRemoteProject();
      await expect.poll(() => app.attempt).toBe(1);
      await app.sshEvent({ method: 'agent.connected', params: { protocol: app.hostProtocol } });
    }
    const project = page.locator('#session-tray-project-trigger');
    await expect(page.locator('#task')).toBeEnabled();
    await project.click();
    await page.getByRole('button', { name: 'No Project', exact: true }).click();
    await expect(project).toContainText('No Project');
    const task = page.locator('#task');
    await task.fill('Make a game');
    await task.press('Enter');
    const calls = () => remote
      ? app.requests.filter(r => r.method === 'ssh.request').map(r => r.params)
      : app.requests;
    await expect.poll(() => calls().find(r => r.method === 'agent.start')?.params.workspace).toBe(group);
    expect(calls().some(r => r.method === 'workspace.add' || r.method === 'worktree.create')).toBe(false);
    if (remote) expect(app.requests.some(r => r.method === 'agent.start')).toBe(false);
  });
}

test('the Conversations shortcut keeps Cloud selected and leaves the repository', async ({ page }) => {
  const cloud = new CloudHarness(page, { desktop: true });
  cloud.meStatus = 200;
  cloud.sessionSettings.set(sessionA, { github_resource: { repo: 'moonbitlang/core', branch: 'main' } });
  await cloud.install();
  await cloud.goto();
  const repo = page.locator('.workspace-row').filter({
    has: page.getByRole('button', { name: 'moonbitlang/core', exact: true }),
  });
  await repo.hover();
  await repo.getByRole('button', { name: 'New conversation in this project' }).click();
  const project = page.locator('#session-tray-project-trigger');
  await expect(project).toContainText('moonbitlang/core');
  await page.getByRole('button', { name: 'New conversation', exact: true }).click();
  await expect(page.locator('#session-tray-env-trigger')).toContainText('Cloud');
  await expect(project).toContainText('No Project');
});

test('an independent conversation can be reopened without projects and recovers only on request', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.workspaces = [];
  await app.install();
  host(app);
  app.onRpc('session.list', () => ({ groups: [{
    workspace: group, name: 'Conversations', session_root: '/home/test/.openseek/conversation',
    sessions: app.liveSessions, error: '',
  }] }));
  app.onRpc('conversation.workspace', ({ params }) => ({
    workspace: group,
    directory: params.recreate ? group + '/session-1' : null,
    missing: !params.recreate,
    shared: false,
  }));
  await app.goto();
  await app.openSession();
  const recover = page.getByRole('button', { name: 'Create empty folder' });
  await expect(recover).toBeVisible();
  const calls = () => app.requests.filter(r => r.method === 'conversation.workspace' && r.params.recreate);
  expect(calls()).toHaveLength(0);
  await recover.click();
  await expect(recover).toBeHidden();
  expect(calls().map(r => r.params.session)).toEqual(['session-1']);
  await page.locator('#task').fill('Continue working');
  await page.locator('#task').press('Enter');
  await expect.poll(() => app.requests.find(r => r.method === 'agent.start')?.params.workspace).toBe(group);
});

test('No Project can start a draft with an empty project list', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.workspaces = [];
  app.liveSessions = [];
  await app.install();
  host(app);
  await app.goto();
  await page.locator('#session-tray-project-trigger').click();
  await page.getByRole('button', { name: 'No Project', exact: true }).click();
  const task = page.locator('#task');
  await task.fill('Draft without projects');
  app.notify('workspace.changed', { workspaces: ['/added'], chat_root: app.chatRoot });
  await expect(page.getByText('added', { exact: true }).first()).toBeVisible();
  await expect(task).toHaveValue('Draft without projects');
  await task.press('Enter');
  await expect.poll(() => app.requests.find(r => r.method === 'agent.start')?.params.workspace).toBe(group);
});
