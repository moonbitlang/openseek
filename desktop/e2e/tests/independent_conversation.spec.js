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
    await page.locator('#session-tray-no-project').click();
    const conversations = page.locator('[aria-controls="section:openseek.conversations:group:content"]');
    await conversations.click();
    await expect(conversations).toHaveAttribute('aria-expanded', 'false');
    const task = page.locator('#task');
    await task.fill('Make a game');
    await task.press('Enter');
    const calls = () => remote
      ? app.requests.filter(r => r.method === 'ssh.request').map(r => r.params)
      : app.requests;
    await expect.poll(() => calls().find(r => r.method === 'agent.start')?.params.workspace).toBe(group);
    await expect(conversations).toHaveAttribute('aria-expanded', 'true');
    await expect(page.locator('[id="section:openseek.conversations:group:content"] [aria-current="true"]'))
      .toBeInViewport({ ratio: 1 });
    expect(calls().some(r => r.method === 'workspace.add' || r.method === 'worktree.create')).toBe(false);
    if (remote) expect(app.requests.some(r => r.method === 'agent.start')).toBe(false);
  });
}

test('pasting into a new SSH conversation keeps bytes on the client until Send', async ({ page }) => {
  const app = new SshBrowserHarness(page);
  await app.install();
  host(app);
  await app.goto();
  await app.openRemoteProject();
  await expect.poll(() => app.attempt).toBe(1);
  await app.sshEvent({ method: 'agent.connected', params: { protocol: app.hostProtocol } });
  const project = page.locator('#session-tray-project-trigger');
  await project.click();
  const noProject = page.locator('#session-tray-no-project');
  const label = await noProject.innerText();
  await noProject.click();
  // Both drafts have an attachment button. Wait for the selected destination.
  await expect(project).toHaveText(label);
  const calls = () => app.requests.filter(r => r.method === 'ssh.request').map(r => r.params);
  const imports = () => calls().filter(r => r.method === 'fs.import_attachment');
  await expect(page.locator('#composer-attach')).toBeVisible();
  await page.locator('#task').evaluate(target => {
    const transfer = new DataTransfer();
    transfer.items.add(new File(['notes'], 'notes.txt', { type: 'text/plain' }));
    target.dispatchEvent(new ClipboardEvent('paste', { clipboardData: transfer, bubbles: true, cancelable: true }));
  });
  await expect(page.locator('.composer .mention-chip').filter({ hasText: 'notes.txt' })).toBeVisible();
  expect(calls().some(r => r.method === 'fs.prepare_attachment')).toBe(false);
  expect(imports()).toHaveLength(0);
  await page.locator('#send').click();
  await expect.poll(() => calls().find(r => r.method === 'agent.start')?.params.task).toContain('notes.txt');
  expect(imports().map(r => r.params.workspace)).toEqual([group]);
  expect(imports()[0].params.source.data_base64).toBe(Buffer.from('notes').toString('base64'));
});

test('the first shell command identifies its standalone workspace before a directory exists', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  host(app);
  await app.goto();
  await page.locator('#session-tray-project-trigger').click();
  await page.locator('#session-tray-no-project').click();
  const task = page.locator('#task');
  await task.pressSequentially('!pwd');
  await task.press('Enter');
  await expect.poll(() => app.requests.find(r => r.method === 'terminal.open')?.params)
    .toMatchObject({ workspace: group, command: 'pwd' });
});

test('standalone attachments are removable and import only on first Send', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  const imports = () => app.requests.filter(r => r.method === 'fs.import_attachment');
  app.onRpc('workspace.list', (_, next) => ({ ...next(), conversation_workspace: group }));
  app.onRpc('conversation.workspace', ({ params: { session } }) => ({
    workspace: group, directory: imports().length ? group + '/' + session : null,
    missing: false, shared: false,
  }));
  await app.goto();
  await page.locator('#session-tray-project-trigger').click();
  await page.locator('#session-tray-no-project').click();
  const choose = async (...names) => {
    const chooser = page.waitForEvent('filechooser');
    await page.locator('#composer-attach').click();
    await (await chooser).setFiles(names.map(name => ({
      name, mimeType: 'text/plain', buffer: Buffer.from(name),
    })));
  };
  const chips = page.locator('.composer .mention-chip');
  await choose('cancel.txt');
  await chips.filter({ hasText: 'cancel.txt' }).locator('.mention-remove').click();
  await expect(chips).toHaveCount(0);
  expect(imports()).toHaveLength(0);
  await choose('one.txt', 'two.txt');
  await expect(chips).toHaveCount(2);
  expect(imports()).toHaveLength(0);
  await page.locator('#task').fill('Compare both documents');
  await page.locator('#task').press('Enter');
  const start = () => app.requests.find(r => r.method === 'agent.start')?.params;
  await expect.poll(start).toMatchObject({ workspace: group });
  expect(imports().map(r => r.params.session)).toEqual([start().session, start().session]);
  for (const request of imports()) {
    expect(request.params.workspace).toBe(group);
    expect(start().task).toContain(request.params.source.name);
  }
});

test('a new independent conversation stays hidden until the user opens the sidebar', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.workspaces = Array.from({ length: 32 }, (_, i) => '/project-' + i);
  await app.install();
  host(app);
  await app.goto();
  await page.locator('#session-tray-project-trigger').click();
  await page.locator('#session-tray-no-project').click();
  const toggle = page.locator('button.sidebar-toggle');
  await toggle.click();
  await page.locator('#task').fill('Start without a project');
  await page.locator('#task').press('Enter');
  const row = page.locator('[id="section:openseek.conversations:group:content"] [aria-current="true"]');
  await expect(row).toBeAttached();
  await expect(row).toBeHidden();
  await toggle.click();
  await expect(row).toBeInViewport({ ratio: 1 });
});

test('choosing no project keeps Cloud selected and leaves the repository', async ({ page }) => {
  const cloud = new CloudHarness(page, { desktop: true });
  cloud.meStatus = 200;
  cloud.projects = [{ id: 'core', name: 'moonbitlang/core' }];
  cloud.sessionSettings.set(sessionA, { project_id: 'core', github_resource: { repo: 'moonbitlang/core', branch: 'main' } });
  await cloud.install();
  await cloud.goto();
  const repo = page.locator('[data-project-root="core"]');
  await repo.getByRole('button', { name: 'moonbitlang/core', exact: true }).hover();
  await repo.getByTestId('new-project-conversation').click();
  const project = page.locator('#session-tray-project-trigger');
  await expect(project).toContainText('moonbitlang/core');
  await project.click();
  await page.locator('#session-tray-no-project').click();
  const task = page.locator('#task');
  await task.fill('Start outside the repository');
  await task.press('Enter');
  const creation = () => cloud.requests.find(r => r.method === 'POST' && r.path === '/v1/sessions');
  await expect.poll(creation).toBeDefined();
  expect(JSON.parse(creation().body)).not.toHaveProperty('github_resource');
  expect(JSON.parse(creation().body)).not.toHaveProperty('project_id');
});

test('the Cloud picker switches between equally named projects before first send', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.projects = [{ id: 'first', name: 'Core' }, { id: 'second', name: 'Core' }];
  await cloud.install();
  await cloud.goto();
  const first = page.locator('[data-project-root="first"]');
  await first.hover();
  await first.getByTestId('new-project-conversation').click();
  await page.locator('#session-tray-project-trigger').click();
  await page.locator('#session-tray-cloud-project-second').click();
  const task = page.locator('#task');
  await task.fill('Open this project');
  await task.press('Enter');
  const creation = () => cloud.requests.find(r => r.method === 'POST' && r.path === '/v1/sessions');
  await expect.poll(creation).toBeDefined();
  const body = JSON.parse(creation().body);
  expect(body.project_id).toBe('second');
  expect(body).not.toHaveProperty('github_resource');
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
  const recover = page.locator('#conversation-directory-action');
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

test('an independent run is stoppable when it arrives before the project list', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  host(app);
  const root = '/home/test/.openseek/conversation';
  let release;
  const catalog = new Promise(resolve => { release = resolve; });
  app.onRpc('workspace.list', async (_, next) => {
    await catalog;
    return next();
  });
  app.onRpc('session.list', () => ({ groups: [{
    workspace: group, name: 'Conversations', session_root: root,
    sessions: app.liveSessions, error: '',
  }] }));
  app.onRpc('agent.runs', (_, next) => ({ ...next(), runs: [{
    session: 'session-1', session_root: root, run_id: 'existing-run',
    model: 'deepseek-v4-flash', max_steps: 1000,
  }] }));
  await app.goto();
  await expect.poll(() => app.requests.some(r => r.method === 'agent.runs')).toBe(true);
  release();
  await app.openSession();
  await page.locator('#stop').click();
  await expect.poll(() => app.requests.find(r => r.method === 'agent.cancel')?.params.run_id)
    .toBe('existing-run');
});

test('No Project can start a draft with an empty project list', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.workspaces = [];
  app.liveSessions = [];
  await app.install();
  host(app);
  await app.goto();
  await page.locator('#session-tray-project-trigger').click();
  await page.locator('#session-tray-no-project').click();
  const task = page.locator('#task');
  await task.fill('Draft without projects');
  app.notify('workspace.changed', { workspaces: app.projects(['/added']), chat_root: app.chatRoot });
  await expect(page.getByText('added', { exact: true }).first()).toBeVisible();
  await expect(task).toHaveValue('Draft without projects');
  await task.press('Enter');
  await expect.poll(() => app.requests.find(r => r.method === 'agent.start')?.params.workspace).toBe(group);
});
