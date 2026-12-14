import { test, expect } from './support/test.js';
import { selectAccountMenuItem } from './support/account_menu.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const details = page => page.getByRole('dialog', { name: 'Skill details', exact: true });
const library = page => page.getByRole('dialog', { name: 'Skills', exact: true });

const market = {
  name: 'wayfinder', module_name: 'Yoorkin/wayfinder',
  version: '0.1.0', description: 'Plan uncertain work.', author: 'Yoorkin', repository: '',
};
const installed = {
  id: 'yoorkin-wayfinder', name: 'wayfinder', description: market.description,
  source: 'Yoorkin/wayfinder@0.1.0',
  registry: { module_name: 'Yoorkin/wayfinder' },
  enabled: true,
  builtin: false,
};

class SkillsHarness extends DesktopBrowserHarness {
  constructor(page, alreadyInstalled = false) {
    super(page);
    this.installedSkills = alreadyInstalled ? [structuredClone(installed)] : [];
    this.catalogSkills = [structuredClone(market)];
    this.builtin = false;
    this.catalogError = null;
  }

  replyFor(request) {
    switch (request.method) {
      case 'skills.catalog': return this.catalogError
        ? { error: this.catalogError }
        : { skills: this.catalogSkills };
      case 'skills.content':
        return { kind: 'content', content: '# Wayfinder\n\nPlan uncertain work.', absolute: '', sig: '' };
      case 'skills.installed_content':
        return {
          kind: 'content',
          content: '# Wayfinder\n\nPlan uncertain work.\n\nInstalled body preview.',
          absolute: '',
          sig: '',
        };
      case 'skills.install': {
        const previous = this.installedSkills.find(skill => skill.id === installed.id);
        const updated = {
          ...structuredClone(installed),
          source: `${request.params.module_name}@${request.params.version}`,
          enabled: previous?.enabled ?? true,
          builtin: this.builtin,
        };
        this.installedSkills = [updated];
        this.builtinSkillErrors = [];
        return { installed: updated };
      }
      case 'skills.uninstall':
        if (request.params.id !== installed.id) throw new Error('Wrong library id');
        this.installedSkills = [];
        return { removed: true };
      default: return super.replyFor(request);
    }
  }

  holdReplyAfterCommit(method) {
    let release;
    const gate = new Promise(resolve => { release = resolve; });
    this.onRpc(method, (_request, next) => {
      const result = next();
      this.notify('skills.changed', {});
      return gate.then(() => result);
    });
    return release;
  }

  // Skills reads its catalog once, when it opens. Before the host socket is
  // open that read fails as "connection is down" and is not repeated, so open
  // Skills only once the page has sent a request over a new socket.
  async openSkills(previousRequests = 0) {
    await expect.poll(() => this.requests.length).toBeGreaterThan(previousRequests);
    await selectAccountMenuItem(this.page, 'Skills');
  }

  async openDetails(section = 'Discover') {
    await this.install();
    await this.goto();
    await this.openSkills();
    if (section === 'Installed') await library(this.page).getByRole('tab', { name: /^Installed/ }).click();
    await library(this.page).locator('.skill-summary').filter({ hasText: installed.name }).first().click();
    await expect.poll(() => this.requests.some(request =>
      request.method === 'skills.content' || request.method === 'skills.installed_content')).toBe(true);
  }

  async performAction(name) {
    if (name === 'Uninstall') {
      await this.page.locator('.skill-detail-page').getByRole('button', { name: 'Manage skill', exact: true }).click();
    }
    await details(this.page).getByRole(name === 'Uninstall' ? 'menuitem' : 'button', { name, exact: true }).click();
  }
}

test('install, failed uninstall retry, and uninstall work from the same catalog detail page', async ({ page }) => {
  const app = new SkillsHarness(page);
  await app.openDetails();
  await details(page).getByRole('button', { name: 'Install', exact: true }).click();
  await expect(details(page).getByRole('button', { name: 'Manage skill', exact: true })).toBeVisible();
  app.rpcErrors.set('skills.uninstall', 'Cannot remove skill: permission denied');
  await app.performAction('Uninstall');
  await expect(page.locator('.skill-detail-page')).toContainText('Cannot remove skill: permission denied');
  await expect(details(page).getByRole('button', { name: 'Manage skill', exact: true })).toBeEnabled();
  app.rpcErrors.delete('skills.uninstall');
  await app.performAction('Uninstall');
  await expect(details(page).getByRole('button', { name: 'Install', exact: true })).toBeVisible();
  expect(app.requests.filter(r => r.method === 'skills.uninstall').map(r => r.params.id)).toEqual([installed.id, installed.id]);
});

test('late uninstall errors stay with their skill across navigation and retry', async ({ page }) => {
  const app = new SkillsHarness(page, true);
  app.catalogSkills.push({ ...market, name: 'widget', module_name: 'acme/widget' });
  let release;
  const pending = new Promise(resolve => { release = resolve; });
  let failWayfinder = true;
  app.mockRpc({
    'skills.install': (request, next) => request.params.module_name === 'acme/widget'
      ? { error: 'Widget install failed' }
      : next(),
    'skills.uninstall': (_request, next) => (failWayfinder ? pending : next()),
  });
  await app.openDetails();
  const detail = page.locator('.skill-detail-page');
  const back = details(page).getByRole('button', { name: 'Dismiss', exact: true });
  await app.performAction('Uninstall');
  await expect(detail.locator('.skill-detail-action')).toBeDisabled();
  await back.click();
  await page.locator('.skill-summary').filter({ hasText: 'widget' }).first().click();
  await detail.getByRole('button', { name: 'Install', exact: true }).click();
  await expect(detail.locator('.skills-notice')).toHaveText('Widget install failed');
  release({ error: 'Wayfinder operation failed after navigation' });
  await back.click();
  // A late completion cannot overwrite B's error, including cached navigation.
  await page.locator('.skill-summary').filter({ hasText: 'widget' }).first().click();
  await expect(detail.locator('.skills-notice')).toHaveText('Widget install failed');
  await back.click();
  await page.locator('.skill-summary').filter({ hasText: 'wayfinder' }).first().click();
  await expect(detail.locator('.skills-notice')).toHaveText('Wayfinder operation failed after navigation');
  failWayfinder = false;
  await app.performAction('Uninstall');
  await expect(detail.getByRole('button', { name: 'Install', exact: true })).toBeEnabled();
  await expect(detail.locator('.skills-notice')).toHaveCount(0);
  await back.click();
  await expect(page.locator('.skills-notice')).toContainText('Widget install failed');
});

test('skill enablement survives list/detail navigation, reload, and handwritten move retry', async ({ page }) => {
  const app = new SkillsHarness(page, true);
  await app.openDetails();
  const toggle = details(page).getByRole('switch');
  const contentReads = app.requests.filter(r => r.method === 'skills.installed_content').length;
  await expect(toggle).toHaveAttribute('aria-checked', 'true');
  await toggle.click();
  await expect(toggle).toHaveAttribute('aria-checked', 'false');
  expect(app.requests.filter(r => r.method === 'skills.installed_content')).toHaveLength(contentReads);
  expect(app.requests.filter(r => r.method === 'skills.set_enabled').map(r => r.params))
    .toEqual([{ id: installed.id, enabled: false }]);
  await details(page).getByRole('button', { name: 'Dismiss', exact: true }).click();
  const installedTab = library(page).getByRole('tab', { name: /^Installed/ });
  await installedTab.click();
  const listToggle = library(page).getByRole('switch').first();
  await expect(listToggle).toHaveAttribute('aria-checked', 'false');
  app.installedSkills.push({ ...installed, id: 'My notes', name: 'My notes', source: '', registry: undefined, enabled: true });
  const beforeReload = app.requests.length;
  await page.reload();
  await app.openSkills(beforeReload);
  await installedTab.click();
  await expect(listToggle).toHaveAttribute('aria-checked', 'false');
  await listToggle.click();
  await expect(listToggle).toHaveAttribute('aria-checked', 'true');
  expect(app.requests.filter(r => r.method === 'skills.set_enabled').map(r => r.params))
    .toEqual([{ id: installed.id, enabled: false }, { id: installed.id, enabled: true }]);

  // A failed handwritten skill move preserves its state and can be retried.
  await library(page).locator('.skill-summary').filter({ hasText: 'My notes' }).first().click();
  app.rpcErrors.set('skills.set_enabled', 'Cannot move skill: permission denied');
  await toggle.click();
  await expect(page.locator('.skill-detail-page .skills-notice')).toHaveText('Cannot move skill: permission denied');
  await expect(toggle).toHaveAttribute('aria-checked', 'true');
  await expect(toggle).toBeEnabled();
  app.rpcErrors.delete('skills.set_enabled');
  await toggle.click();
  await expect(toggle).toHaveAttribute('aria-checked', 'false');
  await expect(page.locator('.skill-detail-page .skills-notice')).toHaveCount(0);
});

test('enablement remains independent while updating an initially enabled skill', async ({ page }) => {
  const app = new SkillsHarness(page, true);
  app.installedSkills[0].enabled = true;
  app.catalogSkills[0].version = '0.1.1';
  let release;
  const update = new Promise(resolve => { release = resolve; });
  app.onRpc('skills.install', (_request, next) => update.then(() => next()));
  await app.openDetails();
  const contentReads = app.requests.filter(r => r.method === 'skills.installed_content').length;
  await details(page).getByRole('button', { name: 'Manage skill', exact: true }).click();
  await page.getByRole('menuitem', { name: 'Update to 0.1.1', exact: true }).click();
  const management = page.locator('.skill-detail-action');
  await expect(management).toBeDisabled();
  const toggle = details(page).getByRole('switch');
  await expect(toggle).toBeEnabled();
  await toggle.click();
  await expect(toggle).toHaveAttribute('aria-checked', 'false');
  await expect(management).toBeDisabled();
  expect(app.requests.filter(r => r.method === 'skills.installed_content')).toHaveLength(contentReads);
  expect(app.requests.filter(r => r.method === 'skills.set_enabled').map(r => r.params))
    .toEqual([{ id: installed.id, enabled: false }]);
  release();
  await expect(management).toBeEnabled();
  await expect.poll(() => app.requests.filter(r => r.method === 'skills.installed_content').length)
    .toBe(contentReads + 1);
  await expect(toggle).toHaveAttribute('aria-checked', 'false');
});

test('bundled Host built-ins preview normally and lock enablement, update, and uninstall controls', async ({ page }) => {
  const app = new SkillsHarness(page, true);
  app.installedSkills = [{ ...structuredClone(installed), builtin: true, enabled: true }];
  app.catalogSkills = [{ ...structuredClone(market), version: '0.2.0' }];
  await app.openDetails('Installed');
  const detail = page.locator('.skill-detail-page');
  await expect(detail).toContainText('Built-in');
  await expect(detail).toContainText('Installed body preview.');
  expect(app.requests.filter(r => r.method === 'skills.installed_content').map(r => r.params))
    .toEqual([{ id: installed.id }]);
  expect(app.requests.filter(r => r.method === 'skills.content')).toHaveLength(0);
  await expect(details(page).getByRole('switch')).toHaveCount(0);
  await expect(details(page).getByRole('button', { name: 'Manage skill', exact: true })).toHaveCount(0);
  await expect(detail.locator('.skill-update-badge')).toHaveCount(0);
  await details(page).getByRole('button', { name: 'Dismiss', exact: true }).click();
  await expect(library(page).getByRole('switch')).toHaveCount(0);
  await expect(library(page).locator('.skill-update-badge')).toHaveCount(0);
});

test('installed status filter dismisses on outside click and reopens on the next click', async ({ page }) => {
  const app = new SkillsHarness(page, true);
  await app.install();
  await app.goto();
  await app.openSkills();
  await library(page).getByRole('tab', { name: /^Installed/ }).click();

  const status = library(page).getByRole('combobox', { name: 'Skill status', exact: true });
  await status.click();
  await expect(status).toHaveAttribute('aria-expanded', 'true');
  await expect(page.getByRole('option', { name: 'Disabled', exact: true })).toBeVisible();

  await library(page).getByRole('heading', { name: 'Skills', exact: true }).click();
  await expect(status).toHaveAttribute('aria-expanded', 'false');
  await expect(page.getByRole('option', { name: 'Disabled', exact: true })).toBeHidden();

  await status.click();
  await expect(status).toHaveAttribute('aria-expanded', 'true');
  await page.getByRole('option', { name: 'Disabled', exact: true }).click();
  await expect(status).toContainText('Disabled');
  await expect(library(page).locator('.skills-empty')).toBeVisible();
});
