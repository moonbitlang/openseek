import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const repo = 'https://github.com/moonbitlang/openseek';

function changesCard(panel) {
  return panel.locator('.conv-overview-card').filter({
    has: panel.page().getByRole('button', { name: 'Changes', exact: true }),
  });
}

function requests(app, method) {
  return app.requests.filter(request => request.method === method);
}

async function showOverview(page) {
  const toggle = page.locator('.conv-overview-toggle');
  await toggle.click();
  const panel = page.locator('.conv-overview');
  await expect(toggle).toHaveAttribute('aria-pressed', 'true');
  return panel;
}

test('the changes card lists the checkout and what the agent attached, and removes an attachment', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await page.setViewportSize({ width: 1440, height: 900 });
  app.gitBranch = {
    branch: 'haoxiang/overview-changes',
    diffstat: { added: 120, removed: 8, files: 6, partial: false },
  };
  app.gitPullRequest = {
    branch: 'haoxiang/overview-changes',
    pull_request: {
      number: 2130,
      title: 'Add a changes card to the conversation overview',
      state: 'open',
      draft: false,
      url: `${repo}/pull/2130`,
      base: 'main',
      additions: 120,
      deletions: 8,
      changed_files: 6,
    },
  };
  app.sessionArtifacts['session-1'] = [
    // The checkout's own pull request, attached as well, is listed once.
    { type: 'pull_request', url: `${repo}/pull/2130` },
    { type: 'pull_request', url: `${repo}/pull/2119` },
    { type: 'branch', url: `${repo}/tree/codex/session-artifacts-ui` },
  ];
  // The host keeps only an attached pull request's address; GitHub has the
  // rest.
  app.githubPullRequestSummaries[`${repo}/pull/2119`] = {
    number: 2119,
    title: 'Show session artifacts with the current checkout',
    state: 'closed',
    draft: false,
    url: `${repo}/pull/2119`,
    base: 'main',
    additions: 1726,
    deletions: 358,
    changed_files: 33,
  };
  await app.install();
  await app.goto();
  await app.openSession();
  const panel = await showOverview(page);
  const card = changesCard(panel);
  const rows = card.locator('.conv-changes-row');

  // The checkout appears only once and cannot be removed like an attachment.
  await expect(rows).toHaveCount(3);
  const rowFor = path => rows.filter({ has: page.locator(`a[href="${repo}/${path}"]`) });
  const current = rowFor('pull/2130');
  const attached = rowFor('pull/2119');
  await expect(current.getByRole('link')).toContainText(app.gitPullRequest.pull_request.title);
  await expect(current.getByRole('button', { includeHidden: true })).toHaveCount(0);
  await expect(attached.getByRole('link')).toContainText(app.githubPullRequestSummaries[`${repo}/pull/2119`].title);
  await expect(rowFor('tree/codex/session-artifacts-ui').getByRole('link')).toContainText('codex/session-artifacts-ui');
  expect(requests(app, 'session.artifacts_list').map(request => request.params)).toEqual([{ session: 'session-1' }]);
  // Every attached pull request is looked up, the checkout's own included;
  // branches are not.
  expect(requests(app, 'github.pull_request_summary').map(request => request.params.url).sort()).toEqual([
    `${repo}/pull/2119`,
    `${repo}/pull/2130`,
  ]);

  // Folded, the card is its summary.
  const toggle = card.locator('.conv-overview-card-head button[aria-expanded]');
  await toggle.click();
  await expect(toggle).toHaveAttribute('aria-expanded', 'false');
  await expect(rows).toHaveCount(0);
  await expect(card.locator('.conv-overview-summary')).toBeVisible();
  await toggle.click();

  // Removing an attachment takes it off the conversation's list only.
  await attached.hover();
  await attached.getByRole('button').click();
  await expect(rows).toHaveCount(2);
  await expect(attached).toHaveCount(0);
  expect(requests(app, 'session.artifacts_remove').map(request => request.params)).toEqual([
    { session: 'session-1', artifact: { type: 'pull_request', url: `${repo}/pull/2119` } },
  ]);
});

test('merged attached pull requests fold into one row that unfolds them', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await page.setViewportSize({ width: 1440, height: 900 });
  app.sessionArtifacts['session-1'] = [
    { type: 'pull_request', url: `${repo}/pull/2201` },
    { type: 'pull_request', url: `${repo}/pull/2202` },
    { type: 'pull_request', url: `${repo}/pull/2203` },
  ];
  const summary = (number, state) => ({
    number,
    title: `Pull request ${number}`,
    state,
    draft: false,
    url: `${repo}/pull/${number}`,
    base: 'main',
    additions: 1,
    deletions: 0,
    changed_files: 1,
  });
  app.githubPullRequestSummaries[`${repo}/pull/2201`] = summary(2201, 'open');
  app.githubPullRequestSummaries[`${repo}/pull/2202`] = summary(2202, 'merged');
  app.githubPullRequestSummaries[`${repo}/pull/2203`] = summary(2203, 'merged');
  await app.install();
  await app.goto();
  await app.openSession();
  const panel = await showOverview(page);
  const card = changesCard(panel);
  const rows = card.locator('.conv-changes-row');
  const fold = rows.locator('button[aria-expanded]');

  // The open pull request keeps its row; the merged ones are one row.
  await expect(fold).toBeVisible();
  await expect(fold).toHaveAttribute('aria-expanded', 'false');
  await expect(rows).toHaveCount(2);
  await expect(card.getByText('Pull request 2201', { exact: true })).toBeVisible();
  await expect(card.getByText('Pull request 2202', { exact: true })).toHaveCount(0);

  await fold.click();
  await expect(fold).toHaveAttribute('aria-expanded', 'true');
  await expect(rows).toHaveCount(4);
  await expect(card.getByText('Pull request 2202', { exact: true })).toBeVisible();
  await expect(card.getByText('Pull request 2203', { exact: true })).toBeVisible();

  await fold.click();
  await expect(rows).toHaveCount(2);

  // One button takes every merged pull request off the conversation's list.
  const foldRow = rows.filter({ has: page.locator('button[aria-expanded]') });
  await foldRow.hover();
  await foldRow.locator('button:not([aria-expanded])').click();
  await expect(fold).toHaveCount(0);
  await expect(rows).toHaveCount(1);
  await expect(card.getByText('Pull request 2201', { exact: true })).toBeVisible();
  expect(requests(app, 'session.artifacts_remove').map(request => request.params.artifact.url).sort()).toEqual([
    `${repo}/pull/2202`,
    `${repo}/pull/2203`,
  ]);
});
