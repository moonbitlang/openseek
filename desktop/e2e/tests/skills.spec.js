import { test, expect } from './support/test.js';
import { selectAccountMenuItem } from './support/account_menu.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const details = page => page.locator('#skill-detail-dialog');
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
  }

  replyFor(request) {
    switch (request.method) {
      case 'skills.catalog': return { skills: this.catalogSkills };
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
          builtin: false,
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

  // Skills reads its catalog once, when it opens. Before the host socket is
  // open that read fails as "connection is down" and is not repeated, so open
  // Skills only once the page has sent a request over a new socket.
  async openSkills() {
    await expect.poll(() => this.requests.length).toBeGreaterThan(0);
    await selectAccountMenuItem(this.page, 'Skills');
  }

  async openDetails() {
    await this.install();
    await this.goto();
    await this.openSkills();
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

test('installed status filter dismisses on outside click and reopens on the next click', async ({ page }) => {
  const app = new SkillsHarness(page, true);
  await app.install();
  await app.goto();
  await app.openSkills();
  await page.locator('#skills-tab-installed').click();

  const status = page.locator('#skills-status-filter');
  await status.click();
  await expect(status).toHaveAttribute('aria-expanded', 'true');
  await expect(page.getByRole('option', { name: 'Disabled', exact: true })).toBeVisible();

  await library(page).getByRole('heading', { name: 'Skills', exact: true }).click();
  await expect(status).toHaveAttribute('aria-expanded', 'false');
  await expect(page.getByRole('option', { name: 'Disabled', exact: true })).toBeHidden();

  await status.click();
  await expect(status).toHaveAttribute('aria-expanded', 'true');
  await page.getByRole('option', { name: 'Disabled', exact: true }).click();
  await expect(status).toHaveAttribute('aria-expanded', 'false');
  await expect(library(page).locator('.skills-empty')).toBeVisible();
});
