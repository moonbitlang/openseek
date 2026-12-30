import { test, expect } from './support/test.js';
import { openAccountMenu } from './support/account_menu.js';
import { CloudHarness, authOrigin } from './support/cloud_harness.js';

const library = page => page.locator('#skills-dialog');
const row = (page, name) => library(page).locator('.skill-row').filter({
  has: page.getByRole('button', { name }),
});

const alpha = {
  name: 'alpha', module_name: 'acme/alpha', version: '1.0.0',
  description: 'Plan alpha work.', author: 'acme', repository: '',
};

async function openSkills(page) {
  if (!await page.locator('#sidebar-account-menu-trigger').isVisible()) {
    await page.locator('.sidebar-toggle').click();
  }
  await openAccountMenu(page);
  await page.locator('#sidebar-menu-skills').click();
}

test('Cloud skills can be re-enabled after reopening while disable is still pending', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.skillCatalog = [alpha];
  cloud.cloudSkills.push({
    id: 'acme-alpha', name: alpha.name, description: alpha.description,
    source: `${alpha.module_name}@${alpha.version}`, registry: { module_name: alpha.module_name },
    enabled: true, builtin: false,
  });
  const disable = Promise.withResolvers();
  cloud.pauseSkillPatch = disable.promise;
  await cloud.install();
  await page.goto(`${authOrigin}/cloud`);
  await expect(page.locator('#task')).toBeEnabled();

  async function manageAlpha() {
    await openSkills(page);
    await page.locator('#skills-tab-installed').click();
    await row(page, 'alpha').getByRole('button', { name: 'Manage skill', exact: true }).click();
  }
  const patch = enabled => page.waitForResponse(response => response.request().method() === 'PATCH' &&
    new URL(response.url()).pathname === '/v1/me/skills/acme-alpha' &&
    response.request().postDataJSON().enabled === enabled);
  const close = async () => {
    await library(page).getByRole('button', { name: 'Dismiss', exact: true }).click();
    await expect(library(page)).toBeHidden();
  };

  await manageAlpha();
  await page.getByRole('menuitem', { name: 'Disable', exact: true }).click();
  await expect.poll(() => cloud.cloudSkills.find(skill => skill.id === 'acme-alpha').enabled).toBe(false);
  cloud.pauseSkillPatch = null;
  await close();
  await manageAlpha();
  const enable = page.getByRole('menuitem', { name: 'Enable', exact: true });
  await expect(enable).toBeEnabled();
  const enabled = patch(true);
  await enable.click();
  await (await enabled).finished();
  const disabled = patch(false);
  disable.resolve();
  await (await disabled).finished();
  await close();
  await page.locator('#task').fill('$');
  await expect(page.locator('.completion-list .completion-label').filter({ hasText: '$alpha' })).toBeVisible();
});

test('browser Cloud manages the account skill library and completes its skills', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.skillCatalog = [alpha];
  await cloud.install();
  await page.goto(`${authOrigin}/cloud`);
  await expect(page.locator('#task')).toBeEnabled();
  const snapshotReads = () => ({
    catalog: cloud.requests.filter(r => r.method === 'GET' && r.path === '/v1/skills/catalog').length,
    installed: cloud.requests.filter(r => r.method === 'GET' && r.path === '/v1/me/skills').length,
  });
  await expect.poll(snapshotReads).toEqual({ catalog: 1, installed: 1 });
  await openSkills(page);

  // The selector identifies Cloud even when no device page is open.
  await expect(page.locator('#skills-library-trigger')).toContainText('Cloud');
  await row(page, 'alpha').getByRole('button', { name: 'Install', exact: true }).click();
  await expect.poll(() => cloud.requests.some(r => r.method === 'POST' && r.path === '/v1/me/skills')).toBe(true);
  await page.locator('#skills-tab-installed').click();
  // Cloud's built-ins are always on: no switch or menu.
  await expect(row(page, 'typst')).toBeVisible();
  await expect(row(page, 'typst').getByRole('switch')).toHaveCount(0);
  await expect(row(page, 'typst').getByRole('button', { name: 'Manage skill', exact: true })).toHaveCount(0);

  const manage = row(page, 'alpha').getByRole('button', { name: 'Manage skill', exact: true });
  await expect(manage).toBeEnabled();
  const install = cloud.requests.find(request => request.method === 'POST' && request.path === '/v1/me/skills');
  expect(JSON.parse(install.body)).toEqual({ module_name: 'acme/alpha', version: '1.0.0' });
  expect(install.headers.authorization).toMatch(/^Bearer ts_fixture-/);

  // The Cloud composer completes the account's enabled skills.
  await page.keyboard.press('Escape');
  await expect(library(page)).toBeHidden();
  await page.locator('#task').fill('$');
  const labels = page.locator('.completion-list .completion-label');
  await expect(labels.filter({ hasText: '$typst' })).toBeVisible();
  await expect(labels.filter({ hasText: '$alpha' })).toBeVisible();

  async function setEnabled(tab, enabled) {
    await openSkills(page);
    await page.locator(`#skills-tab-${tab}`).click();
    await manage.click();
    const patched = page.waitForResponse(response => response.request().method() === 'PATCH' &&
      new URL(response.url()).pathname === '/v1/me/skills/acme-alpha');
    await page.getByRole('menuitem', { name: enabled ? 'Enable' : 'Disable', exact: true }).click();
    const response = await patched;
    expect(response.request().postDataJSON()).toEqual({ enabled });
    expect(response.ok()).toBe(true);
    await response.finished();
    await library(page).getByRole('button', { name: 'Dismiss', exact: true }).click();
    await expect(library(page)).toBeHidden();
    await page.locator('#task').fill('');
    await page.locator('#task').fill('$');
    await expect(labels.filter({ hasText: '$typst' })).toBeVisible();
    await expect(labels.filter({ hasText: '$alpha' })).toHaveCount(enabled ? 1 : 0);
    expect(snapshotReads()).toEqual({ catalog: 1, installed: 1 });
  }

  await setEnabled('discover', false);
  await setEnabled('installed', true);

  await page.locator('#task').fill('Use $typ');
  await page.locator('.completion-item').filter({ hasText: '$typst' }).click();
  await expect(page.locator('.composer .mention-chip')).toContainText('typst');
  await page.locator('#send').click();
  await expect.poll(() => cloud.postCount).toBe(1);
  const sent = cloud.requests.find(r => r.method === 'POST' && r.path.endsWith('/commands'));
  expect(JSON.parse(sent.body).command.content).toContain('<skill name="typst"/>');

  expect(cloud.device.requests.filter(request => request.method.startsWith('skills.'))).toEqual([]);
});
