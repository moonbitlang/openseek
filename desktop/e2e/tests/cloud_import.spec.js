import { test, expect } from './support/test.js';
import { CloudHarness, importedSession } from './support/cloud_harness.js';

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
        })),
      },
    });
  });
  await cloud.goto();
  await cloud.create();
  await page.locator('#session-tray-project-trigger').click();
  const primary = page.locator('.session-tray-popover > .session-tray-pane:not(.session-tray-subpane)');
  await expect(primary).toBeVisible();
  const github = primary.getByRole('button', { name: /GitHub/ });
  const subpane = page.locator('.session-tray-github-pane');
  try {
    await github.hover();
    await expect(subpane).toBeVisible();
  } finally {
    releaseRepos();
  }
  const repo = subpane.getByRole('button', { name: 'moonbit-community/repo-14' });
  await expect(repo).toBeVisible();
  await page.setViewportSize({ width: 560, height: 600 });
  await repo.click({ trial: true });
  await subpane.locator('.session-tray-subpane-back').click();
  await expect(subpane).toHaveCount(0);
  await expect(primary).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(primary).toHaveCount(0);

  // Under This computer environment, From GitHub is NOT offered in the project menu;
  // tall multiline drafts in a short viewport keep the top project search box reachable.
  await page.setViewportSize({ width: 720, height: 500 });
  await page.locator('#session-tray-env-trigger').click();
  await page.locator('.session-tray-popover').getByRole('button', { name: /^This computer/i }).click();
  await page.locator('#task').fill(Array.from({ length: 14 }, (_, i) => `Line ${i + 1}`).join('\n'));
  await page.locator('#session-tray-project-trigger').click();
  const searchInput = primary.getByRole('textbox');
  await expect(searchInput).toBeInViewport();
  await expect(github).toHaveCount(0);
  await searchInput.fill('workspace');
  await expect(searchInput).toHaveValue('workspace');
});
