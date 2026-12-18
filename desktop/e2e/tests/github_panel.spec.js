import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('GitHub inventory, PR details and checkout follow live language changes', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  const item = { number: 42, title: 'Keep this PR title', url: 'https://github.com/owner/project/pull/42', author: 'contributor', draft: false };
  app.mockRpc({
    'github.list': request => ({
      repository: 'owner/project', repository_url: 'https://github.com/owner/project', has_more: false,
      items: request.params.kind === 'issues' ? [] : [item],
    }),
    'github.pull_request': () => ({
      item, state: 'OPEN', mergeable: 'MERGEABLE', base: 'main', head: 'feature',
      body_html: '<p>Keep the original description.</p>', additions: 2, deletions: 1, changed_files: 1,
      checks: [],
      comments: [], created_at: '2026-01-02T00:00:00Z',
      reviewers: [], assignees: [], labels: [],
    }),
    'github.checkout': () => ({ status: 'uncommitted_changes' }),
  });
  await app.install();
  await app.goto();
  await app.openSession();
  await app.openReview();
  await page.locator('#dock-new-tab').click();
  await page.locator('#dock-new-tab-menu').getByRole('menuitem', { name: 'GitHub', exact: true }).click();
  const panel = page.locator('.github-panel');
  await panel.locator('.github-item-open').click();
  const checkout = panel.locator('button[data-pr-number="42"]');
  const initialLabel = await checkout.getAttribute('aria-label');
  for (const tag of ['ja', 'zh-Hans']) {
    await page.evaluate(next => {
      Object.defineProperty(navigator, 'languages', { configurable: true, value: [next] });
      window.dispatchEvent(new Event('languagechange'));
    }, tag);
    await expect(page.locator('html')).toHaveAttribute('lang', tag);
    const title = panel.getByRole('heading', { level: 1 });
    await expect(title).toContainText(item.title);
    await expect(title).toContainText(String(item.number));
    await expect(checkout).toHaveAccessibleName(/42/);
    await expect(checkout).not.toHaveAccessibleName(initialLabel);
    await expect(panel.locator('.github-description .markdown')).toHaveText('Keep the original description.');
    const merge = panel.locator('.github-merge-description');
    await expect(merge).toContainText('main');
    await expect(merge).toContainText('feature');
  }
  await checkout.click();
  const dialog = page.locator('#github-checkout-dialog');
  await expect(dialog).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(checkout).toBeFocused();
  expect(app.requests.filter(request => request.method === 'github.pull_request')).toHaveLength(1);
  expect(app.requests.filter(request => request.method === 'github.checkout').map(request => request.params.changes)).toEqual(['ask']);
});

test('GitHub dock retries avatar errors without losing its inventories and supports keyboard disclosure', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  let avatarFailed = true;
  app.onRpc('github.list', request => {
    const { kind } = request.params;
    return {
      repository: 'owner/project', repository_url: 'https://github.com/owner/project', has_more: false,
      avatar_error: avatarFailed ? 'Could not load GitHub avatars: offline' : undefined,
      items: [{
        number: 1, title: `${kind} 1`,
        url: `https://github.com/owner/project/${kind === 'issues' ? 'issues' : 'pull'}/1`,
        author: 'contributor', avatar_url: 'https://avatars.githubusercontent.com/u/1?s=32', draft: kind !== 'issues',
      }],
    };
  });
  await page.route('https://avatars.githubusercontent.com/**', route => route.fulfill({
    contentType: 'image/svg+xml', body: '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" fill="#729ac4"/></svg>',
  }));
  await app.install();
  await app.goto();
  await app.openSession();
  await app.openReview();
  await page.locator('#dock-new-tab').click();
  await page.locator('#dock-new-tab-menu').getByRole('menuitem', { name: 'GitHub', exact: true }).click();
  const panel = page.locator('.github-panel');
  await expect(panel).toBeVisible();
  const pulls = panel.locator('.github-pulls');
  await expect(pulls.locator('.github-item')).toHaveCount(1);
  await expect(panel.locator('.github-issues .github-item')).toHaveCount(1);
  // Avatar errors retain the inventory and retry clears the warning.
  await expect(pulls.getByRole('alert')).toContainText('offline');
  avatarFailed = false;
  await pulls.getByRole('alert').getByRole('button').click();
  await expect(pulls.getByRole('alert')).toHaveCount(0);
  await expect(pulls.locator('.github-item')).toHaveCount(1);
  const created = panel.getByRole('button', { name: 'Created By Me', exact: true });
  await expect(created).toHaveAttribute('aria-expanded', 'false');
  await created.focus();
  await page.keyboard.press('Enter');
  await expect(created).toHaveAttribute('aria-expanded', 'true');
  await expect(pulls.locator('.github-item')).toHaveCount(2);
  await page.keyboard.press('Space');
  await expect(created).toHaveAttribute('aria-expanded', 'false');
  const issues = panel.locator('.github-issues .github-section-body');
  await pulls.locator(':scope > button[aria-expanded]').click();
  await expect(panel.locator('.github-pulls .github-section-body')).toHaveCount(0);
  await expect(issues).toBeVisible();
  const listCalls = app.requests.filter(request => request.method === 'github.list');
  expect(listCalls.length).toBeGreaterThanOrEqual(4);
  expect(listCalls.every(request => request.params.cwd === '/workspace')).toBe(true);
});
