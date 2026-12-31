import { test, expect } from './support/test.js';
import { CloudHarness, sessionA, sessionB, sessionC } from './support/cloud_harness.js';
import { historyCacheRows } from './support/cloud_history_cache.js';

const target = page => page.locator('#session-tray-project-trigger');
const editor = page => page.locator('#project-picker-dialog #cloud-project-name');
const project = (page, id) => page.locator(`[data-project-root="${id}"]`);

async function newProject(page) {
  await target(page).click();
  await page.locator('#session-tray-new-cloud-project').click();
}

async function menu(page, id) {
  const row = project(page, id);
  await row.getByRole('button', { expanded: true }).first().hover();
  await row.locator('[id$=":actions-trigger"]').first().click();
}

test('create an empty Cloud project, rename it and send the first message to the same project', async ({ page }) => {
  const cloud = new CloudHarness(page, { desktop: true });
  cloud.meStatus = 200;
  await cloud.install();
  await cloud.goto();
  await newProject(page);
  await editor(page).fill('  Notes  ');
  await editor(page).press('Enter');
  await expect(target(page)).toContainText('Notes');
  const { id } = cloud.projects[0];
  await menu(page, id);
  await page.getByRole('menuitem', { name: /rename/i }).click();
  await editor(page).fill('Docs');
  await page.locator('#project-picker-confirm').click();
  await expect(target(page)).toContainText('Docs');
  const created = () => cloud.requests.filter(r => r.path === '/v1/sessions' && r.method === 'POST');
  expect(created()).toHaveLength(0);
  await page.locator('#task').fill('Draft the README');
  await page.locator('#task').press('Enter');
  await expect.poll(created).toHaveLength(1);
  expect(JSON.parse(created()[0].body).project_id).toBe(id);
});

test('first send reveals the conversation inside a folded project and section', { tag: '@motion' }, async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.projects = Array.from({ length: 32 }, (_, i) => ({ id: 'p' + i, name: 'Project ' + i }));
  await cloud.install();
  await cloud.goto();
  const last = project(page, 'p31');
  await last.getByRole('button', { expanded: true }).first().click();
  await page.locator('[aria-controls="section:openseek.projects:group:content"]').click();
  await target(page).click();
  await page.locator('#session-tray-cloud-project-p31').click();
  await page.locator('#task').fill('Start in this project');
  await page.locator('#task').press('Enter');
  await expect(last.locator(cloud.row(sessionC))).toBeInViewport({ ratio: 1 });
});

test('a failed worktree creation keeps the draft and retries the same creation before sending', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.projects = [{ id: 'repo', name: 'Docs' }];
  cloud.worktreeProjects.add('repo');
  cloud.createStatus = 409;
  await cloud.install();
  await cloud.goto();
  const mode = page.locator('#session-tray-branch-trigger');
  await target(page).click();
  await page.locator('#session-tray-cloud-project-repo').click();
  await mode.click();
  await page.locator('#session-tray-new-worktree').click();
  const task = page.locator('#task');
  const creations = () => cloud.requests.filter(r => r.path === '/v1/sessions' && r.method === 'POST')
    .map(r => JSON.parse(r.body));
  const commands = () => cloud.requests.filter(r => r.path.endsWith('/commands'));
  await task.fill('Make the change separately');
  await task.press('Enter');
  await expect.poll(creations).toHaveLength(1);
  await expect(task).toHaveValue('Make the change separately');
  await expect(mode).toBeVisible();
  const [original] = creations();
  expect(original).toMatchObject({ project_id: 'repo', worktree: true, creation_id: expect.any(String) });
  expect(commands()).toHaveLength(0);
  await expect(cloud.row(sessionC)).toHaveCount(0);
  // A capability refresh after a failed send must never route Enter to
  // the project root. Exercise both keyboard submission and the retry menu.
  cloud.worktreeProjects.clear();
  await target(page).click();
  await page.locator('#session-tray-cloud-project-repo').click();
  await mode.click();
  const retry = page.locator('#session-tray-recheck-worktree');
  await expect(retry).toBeVisible();
  await mode.click();
  await task.press('Enter');
  await expect(task).toHaveValue('Make the change separately');
  await mode.click();
  cloud.worktreeProjects.add('repo');
  await retry.click();
  await mode.click();
  await expect(page.locator('#session-tray-new-worktree')).toBeEnabled();
  await mode.click();
  expect(creations()).toEqual([original]);
  cloud.createStatus = 201;
  await task.press('Enter');
  await expect.poll(commands).toHaveLength(1);
  expect(creations()).toEqual([original, original]);
  expect(commands()[0].path).toBe('/v1/sessions/' + sessionC + '/commands');
  await expect(project(page, 'repo').locator(cloud.row(sessionC))).toBeVisible();
});

test('a missing Cloud worktree must be rebuilt before sending the draft in the original session', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.projects = [{ id: 'repo', name: 'Core' }];
  cloud.sessionSettings.set(sessionA, { project_id: 'repo', worktree_id: 'wt-1' });
  cloud.worktrees.set('repo', [{ name: 'wt-1', base: 'abc', sessions: [sessionA], path: '/repo/.worktrees/wt-1', present: false }]);
  await cloud.install();
  await cloud.goto();
  await cloud.open();
  const rebuild = page.locator('#conversation-rebuild-worktree');
  await expect(rebuild).toBeVisible();
  const task = page.locator('#task');
  await task.fill('Continue the migration');
  await expect(page.locator('#send')).toBeDisabled();
  await rebuild.click();
  await expect(rebuild).toHaveCount(0);
  await task.press('Enter');
  const operations = () => cloud.requests.filter(r => r.method === 'POST' && /\/(worktree|commands)$/.test(r.path)).map(r => r.path);
  await expect.poll(operations).toEqual([`/v1/sessions/${sessionA}/worktree`, `/v1/sessions/${sessionA}/commands`]);
});

test('project deletion needs confirmation and targets only the selected project ID', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.projects = [{ id: 'one', name: 'Core' }, { id: 'two', name: 'Core' }];
  cloud.sessionSettings.set(sessionA, { project_id: 'one' });
  cloud.sessionSettings.set(sessionB, { project_id: 'two' });
  await cloud.install();
  await cloud.goto();
  await cloud.open(sessionB);
  await cloud.open(sessionA);
  const cached = async () => (await historyCacheRows(page)).map(row => row.session);
  await expect.poll(cached).toHaveLength(2);
  const deletes = () => cloud.requests.filter(r => r.method === 'DELETE' && r.path.startsWith('/v1/projects/'));
  const confirm = page.locator('#delete-chat-confirm');
  await menu(page, 'one');
  await page.getByTestId('destructive-action').click();
  await expect(confirm).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(confirm).toBeHidden();
  expect(deletes()).toHaveLength(0);
  await menu(page, 'one');
  await page.getByTestId('destructive-action').click();
  await confirm.click();
  await expect(project(page, 'one')).toHaveCount(0);
  await expect(project(page, 'two')).toBeVisible();
  await expect(cloud.row(sessionA)).toHaveCount(0);
  expect(deletes().map(r => r.path)).toEqual(['/v1/projects/one']);
  await expect.poll(cached).toEqual([sessionB]);
  cloud.listOffline = true;
  await page.reload();
  await expect(cloud.row(sessionB)).toBeVisible();
  await expect(cloud.row(sessionA)).toHaveCount(0);
  await expect(project(page, 'one')).toHaveCount(0);
  await expect(project(page, 'two')).toBeVisible();
});

test('a Cloud project can be created without GitHub and cancelling leaves the draft intact', async ({ page }) => {
  const cloud = new CloudHarness(page, { domestic: true });
  await cloud.install();
  await page.goto(cloud.authOrigin + '/cloud');
  await page.locator('#task').fill('Keep my draft');
  await newProject(page);
  await editor(page).fill('Cancelled');
  await page.keyboard.press('Escape');
  await expect(editor(page)).toBeHidden();
  await expect(page.locator('#task')).toHaveValue('Keep my draft');
  expect(cloud.projects).toHaveLength(0);
  await newProject(page);
  await editor(page).fill('Notes');
  await page.locator('#project-picker-confirm').click();
  await expect(target(page)).toContainText('Notes');
});

test('the GitHub option opens the existing repository picker without creating a blank project', async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  await cloud.goto();
  await target(page).click();
  await page.locator('#session-tray-import-github').click();
  await expect.poll(() => cloud.requests.some(r => r.path === '/v1/me/github/repos')).toBe(true);
  expect(cloud.requests.some(r => r.method === 'POST' && r.path === '/v1/projects')).toBe(false);
});
