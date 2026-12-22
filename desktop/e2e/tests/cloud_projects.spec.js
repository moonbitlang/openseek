import { test, expect } from './support/test.js';
import { CloudHarness, sessionA, sessionB } from './support/cloud_harness.js';
import { historyCacheRows } from './support/cloud_history_cache.js';

const add = page => page.locator('[id="openseek.projects-add"]');
const editor = page => page.locator('#cloud-project-name');
const project = (page, id) => page.locator(`[data-project-root="${id}"]`);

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
  await add(page).click();
  await page.getByRole('menuitem', { name: /blank project/i }).click();
  await editor(page).fill('  Notes  ');
  await editor(page).press('Enter');
  const target = page.locator('#session-tray-project-trigger');
  await expect(target).toContainText('Notes');
  const { id } = cloud.projects[0];
  await menu(page, id);
  await page.getByRole('menuitem', { name: /rename/i }).click();
  await editor(page).fill('Docs');
  await page.locator('#cloud-project-save').click();
  await expect(target).toContainText('Docs');
  const created = () => cloud.requests.filter(r => r.path === '/v1/sessions' && r.method === 'POST');
  expect(created()).toHaveLength(0);
  await page.locator('#task').fill('Draft the README');
  await page.locator('#task').press('Enter');
  await expect.poll(created).toHaveLength(1);
  expect(JSON.parse(created()[0].body).project_id).toBe(id);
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

test('on a site without GitHub the Cloud add button opens the project editor directly', async ({ page }) => {
  const cloud = new CloudHarness(page, { domestic: true });
  await cloud.install();
  await page.goto(cloud.authOrigin + '/cloud');
  await add(page).click();
  await expect(editor(page)).toBeVisible();
});

test('the GitHub option opens the existing repository picker without creating a blank project', async ({ page }) => {
  const cloud = new CloudHarness(page);
  await cloud.install();
  await cloud.goto();
  await add(page).click();
  await page.getByRole('menuitem', { name: /GitHub/ }).click();
  await expect.poll(() => cloud.requests.some(r => r.path === '/v1/me/github/repos')).toBe(true);
  expect(cloud.requests.some(r => r.method === 'POST' && r.path === '/v1/projects')).toBe(false);
});
