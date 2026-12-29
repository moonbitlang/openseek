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

const listing = {
  item: installed, management: 'manage', market, installed_version: '0.1.0', can_update: false,
};

class SkillsHarness extends DesktopBrowserHarness {
  constructor(page, alreadyInstalled = false) {
    super(page);
    this.skillToInstall = listing;
    this.skillInventory.installed = alreadyInstalled ? [structuredClone(listing)] : [];
    this.skillInventory.available = alreadyInstalled ? [] : [market];
  }

  replyFor(request) {
    switch (request.method) {
      case 'skills.content':
        return { kind: 'content', content: '# Wayfinder\n\nPlan uncertain work.', absolute: '', sig: '' };
      case 'skills.installed_content':
        return {
          kind: 'content',
          content: '# Wayfinder\n\nPlan uncertain work.\n\nInstalled body preview.',
          absolute: '',
          sig: '',
        };
      default: return super.replyFor(request);
    }
  }

  async openSkills() {
    await expect.poll(() => this.inventoryReads).toEqual([{ refresh: false }]);
    await selectAccountMenuItem(this.page, 'Skills');
  }

  async openDetails() {
    await this.install();
    await this.goto();
    await this.openSkills();
    await library(this.page).getByRole('button', { name: installed.name }).click();
    await expect.poll(() => this.requests.some(request =>
      request.method === 'skills.content' || request.method === 'skills.installed_content')).toBe(true);
  }

  get inventoryReads() {
    return this.requests.filter(r => r.method === 'skills.inventory').map(r => r.params);
  }

  async uninstallFromCard() {
    await library(this.page).getByRole('button', { name: 'Manage skill', exact: true }).click();
    await this.page.getByRole('menuitem', { name: 'Uninstall', exact: true }).click();
  }
}

test('skill cards install and retry a failed uninstall without managing skills in the preview', async ({ page }) => {
  const app = new SkillsHarness(page);
  await app.openDetails();
  await expect(details(page)).toBeVisible();
  await expect(details(page).getByRole('button', { name: 'Install', exact: true })).toHaveCount(0);
  await page.keyboard.press('Escape');
  await library(page).getByRole('button', { name: 'Install', exact: true }).click();
  await page.locator('#skills-tab-installed').click();
  const summary = library(page).getByRole('button', { name: installed.name });
  await summary.click();
  expect(app.requests.filter(r => r.method === 'skills.install').map(r => r.params)).toEqual([
    { module_name: market.module_name, version: market.version },
  ]);
  await expect(details(page)).toBeVisible();
  await expect(details(page).getByRole('switch')).toHaveCount(0);
  await expect(details(page).getByRole('button', { name: 'Manage skill', exact: true })).toHaveCount(0);
  await page.keyboard.press('Escape');
  app.rpcErrors.set('skills.uninstall', 'Cannot remove skill: permission denied');
  await app.uninstallFromCard();
  await expect(library(page)).toContainText('Cannot remove skill: permission denied');
  app.rpcErrors.delete('skills.uninstall');
  await app.uninstallFromCard();
  await expect(summary).toHaveCount(0);
  await page.locator('#skills-tab-discover').click();
  await expect(library(page).getByRole('button', { name: 'Install', exact: true })).toBeEnabled();
  expect(app.requests.filter(r => r.method === 'skills.uninstall').map(r => r.params.id)).toEqual([installed.id, installed.id]);
  expect(app.inventoryReads).toEqual([{ refresh: false }]);
  await library(page).getByRole('button', { name: 'Refresh skills' }).click();
  await expect.poll(() => app.inventoryReads).toEqual([{ refresh: false }, { refresh: true }]);
});

test('the host library reuses the prefetched inventory on reopen and applies changes from another client', async ({ page }) => {
  const app = new SkillsHarness(page, true);
  await app.install();
  await app.goto();
  await app.openSkills();
  await page.locator('#skills-tab-installed').click();
  const summary = library(page).getByRole('button', { name: installed.name });
  await expect(summary).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(library(page)).toBeHidden();
  await app.openSkills();
  await page.locator('#skills-tab-installed').click();
  await expect(summary).toBeVisible();

  app.notify('skills.changed', { kind: 'removed', id: installed.id });
  await expect(summary).toHaveCount(0);
  app.notify('skills.changed', { kind: 'upsert', item: listing });
  await expect(summary).toBeVisible();
  await page.locator('#skills-status-filter').click();
  await page.getByRole('option', { name: 'Disabled', exact: true }).click();
  await expect(summary).toHaveCount(0);
  app.notify('skills.changed', { kind: 'enabled', id: installed.id, enabled: false });
  await expect(summary).toBeVisible();
  expect(app.inventoryReads).toEqual([{ refresh: false }]);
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
