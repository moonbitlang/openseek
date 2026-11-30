import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { CloudHarness, authOrigin, sessionA, sessionB } from './support/cloud_harness.js';

async function openSearch(page, app) {
  await app.install();
  await app.goto();
  await page.getByRole('button', { name: 'Work', exact: true }).click();
  const input = page.getByRole('textbox', { name: 'Search conversations', exact: true });
  await input.focus();
  return input;
}

function fixture(page) {
  const app = new DesktopBrowserHarness(page);
  app.liveSessions = [
    { id: 'session-1', title: 'Unicode support', updated_at_ms: 3 },
    { id: 'body-only', title: 'Terminal rendering', updated_at_ms: 2 },
    { id: 'title-only', title: 'Unicode terminal notes', updated_at_ms: 1 },
  ];
  app.archivedSessions = [{ id: 'archived-1', title: 'Earlier Unicode discussion', updated_at_ms: 1 }];
  return app;
}

// Folded sections, projects and sub-runs keep their rows mounted. Count only
// titles exposed to the reader, including while the content box animates.
const rows = page => page.locator(
  'aside .sidebar-group-content .conversation-open',
).and(page.getByRole('button'));

test('inline title search reuses project rows and keeps results when opening unloaded history', async ({ page }) => {
  const app = fixture(page);
  const input = await openSearch(page, app);
  await input.fill('Unicode');
  // Archived conversations are on Settings' archived page, not in search.
  await expect(rows(page)).toHaveCount(2);
  await expect(rows(page).filter({ hasText: 'Earlier Unicode discussion' })).toHaveCount(0);
  await expect(rows(page).filter({ hasText: 'Terminal rendering' })).toHaveCount(0);
  const match = rows(page).filter({ hasText: 'Unicode terminal notes' }).getByText('Unicode', { exact: true });
  await expect(match).toBeVisible();
  await expect.poll(() => match.evaluate(element =>
    Number(getComputedStyle(element).fontWeight) > Number(getComputedStyle(element.parentElement).fontWeight),
  )).toBe(true);
  await expect(page.locator('dialog[open]')).toHaveCount(0);
  await expect(input).toBeFocused();
  await input.press('ArrowDown');
  await expect(page.locator('.conversation-row.search-selected')).toContainText('Unicode terminal notes');
  await input.press('Enter');
  await expect.poll(() => app.requests.some(r => r.method === 'session.load' && r.params.session === 'title-only')).toBe(true);
  await expect(input).toHaveValue('Unicode');
  await expect(rows(page)).toHaveCount(2);
});

test('clear and Escape restore the normal list and keep typing focus; switching modes clears', async ({ page }) => {
  const app = fixture(page);
  const input = await openSearch(page, app);
  await input.fill('no matching text');
  await page.getByRole('button', { name: 'Clear search', exact: true }).click();
  await expect(input).toHaveValue('');
  await expect(input).toBeFocused();
  await expect(rows(page)).toHaveCount(3);
  await input.fill('unicode');
  await input.press('Escape');
  await expect(input).toHaveValue('');
  await expect(input).toBeFocused();
  await input.fill('unicode');
  await page.getByRole('button', { name: 'Chat', exact: true }).click();
  await expect(input).toHaveValue('');
  await input.fill('unicode');
  await expect(rows(page)).toHaveCount(0);
  await page.getByRole('button', { name: 'Work', exact: true }).click();
  await expect(input).toHaveValue('');
});

test('all matching rows bypass compact previews and the old global limit; keyboard selection scrolls', async ({ page }) => {
  const app = fixture(page);
  app.liveSessions = Array.from({ length: 125 }, (_, i) => ({ id: `row-${i}`, title: `Matching conversation ${i}`, updated_at_ms: 125 - i }));
  app.archivedSessions = [];
  const input = await openSearch(page, app);
  await page.locator('.workspace-disclosure').click();
  await expect(rows(page)).toHaveCount(0);
  await input.fill('conversation 124');
  await expect(rows(page)).toHaveCount(1);
  await expect(rows(page)).toHaveText('Matching conversation 124');
  await input.fill('matching');
  await expect(rows(page)).toHaveCount(125);
  for (let i = 0; i < 25; i++) await input.press('ArrowDown');
  const selected = page.locator('.conversation-row.search-selected .conversation-open');
  await expect(selected).toHaveText('Matching conversation 25');
  await expect(input).toBeFocused();
  const row = await selected.boundingBox();
  const list = await page.locator('.sidebar-main').boundingBox();
  expect(row.y).toBeGreaterThanOrEqual(list.y);
  expect(row.y + row.height).toBeLessThanOrEqual(list.y + list.height + 1);
  await input.dispatchEvent('keydown', { key: 'Enter', code: 'Enter', isComposing: true, bubbles: true });
  expect(app.requests.some(r => r.method === 'session.load')).toBe(false);
});

test('Chat search includes Cloud live titles, leaves archived ones out, then removes them on sign-out', async ({ page }) => {
  const app = new CloudHarness(page, { desktop: true });
  app.titles.set(sessionA, 'Matching Cloud live');
  app.titles.set(sessionB, 'Matching Cloud archived');
  app.archived.add(sessionB);
  await app.install();
  await app.goto();
  await page.getByRole('button', { name: 'Chat', exact: true }).click();
  const input = page.getByRole('textbox', { name: 'Search conversations', exact: true });
  await input.fill('matching');
  await expect(rows(page)).toHaveCount(1);
  await expect(rows(page).filter({ hasText: 'Matching Cloud archived' })).toHaveCount(0);
  await rows(page).filter({ hasText: 'Matching Cloud live' }).click();
  await expect(input).toHaveValue('matching');
  await expect(rows(page)).toHaveCount(1);
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await page.getByRole('tab', { name: 'Account', exact: true }).click();
  await page.getByRole('button', { name: 'Sign out', exact: true }).click();
  await expect(app.row(sessionA)).toHaveCount(0);
  await expect(app.row(sessionB)).toHaveCount(0);
  await page.getByRole('dialog', { name: 'Settings', exact: true })
    .getByRole('button', { name: 'Dismiss', exact: true }).click();
  await page.getByRole('button', { name: 'Chat', exact: true }).click();
  await input.fill('matching');
  await expect(rows(page)).toHaveCount(0);
  await input.press('Enter');
});


test('Chat and Work searches isolate Cloud and project history and leave archives out', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.titles.set(sessionA, 'Matching Cloud live');
  cloud.titles.set(sessionB, 'Matching Cloud archive');
  cloud.archived.add(sessionB);
  const app = cloud.device;
  // Retired standalone records must not leak into either search scope.
  const chat = `${app.chatRoot}/Managed`;
  app.workspaces = ['/workspace', '/other', chat];
  app.liveSessions = [
    { id: 'session-1', title: 'Matching work', workspace: '/workspace', updated_at_ms: 1 },
    { id: 'other', title: 'No match', workspace: '/other', updated_at_ms: 1 },
    { id: 'chat', title: 'Matching local chat', workspace: chat, updated_at_ms: 1 },
  ];
  app.archivedSessions = [
    { id: 'work-archive', title: 'Matching work archive', workspace: '/workspace', updated_at_ms: 1 },
    { id: 'chat-archive', title: 'Matching chat archive', workspace: chat, updated_at_ms: 1 },
  ];
  app.sessionGroups = sessions => ({ groups: app.workspaces.map(workspace => ({
    workspace, name: workspace.split('/').at(-1), session_root: `${workspace}/.openseek`,
    sessions: sessions.filter(session => session.workspace === workspace), error: '',
  })) });
  await cloud.install();
  await page.goto(`${authOrigin}/console/index.html?device=device-a`);
  const projects = page.locator('.workspace-disclosure').and(page.getByRole('button'));
  const input = page.getByRole('textbox', { name: 'Search conversations', exact: true });
  await input.fill('matching');
  await expect(rows(page)).toHaveCount(1);
  await expect(projects).toHaveCount(1);
  await expect(projects).toHaveText('workspace');
  await expect(rows(page).filter({ hasText: 'Matching work archive' })).toHaveCount(0);
  await page.getByRole('button', { name: 'Chat', exact: true }).click();
  await expect(input).toHaveValue('');
  await input.fill('matching');
  await expect(rows(page)).toHaveText(['Matching Cloud live']);
  await expect(projects).toHaveCount(0);
  await page.getByRole('button', { name: 'Work', exact: true }).click();
  await expect(input).toHaveValue('');
  await input.fill('matching');
  await expect(rows(page)).toHaveText(['Matching work']);
  await expect(projects).toHaveText('workspace');
});

test('a late catalog refresh respects the current cleared query', async ({ page }) => {
  const app = fixture(page);
  app.rpcDelays.set('session.list', 700);
  const input = await openSearch(page, app);
  await input.fill('unicode');
  await input.press('Escape');
  await expect(input).toHaveValue('');
  await expect(rows(page).filter({ hasText: 'Terminal rendering' })).toHaveCount(1);
  await expect(input).toHaveValue('');
});

test('body search finds non-title matches, deduplicates title+body, renders excerpts, and opens via keyboard', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.liveSessions = [
    { id: 'both', title: 'Ceramic gasket order', updated_at_ms: 3 },
    { id: 'release', title: 'Release notes', updated_at_ms: 2 },
    { id: 'unrelated', title: 'Tool log only', updated_at_ms: 1 },
  ];
  app.archivedSessions = [
    { id: 'archived-body', title: 'Old release', updated_at_ms: 1 },
  ];
  app.sessionSearchHandler = params => ({
    hits: [
      {
        session: 'both',
        workspace: '/workspace',
        title: 'Ceramic gasket order',
        archived: false,
        updated_at_ms: 3,
        title_matched: true,
        excerpt: {
          text: 'Order extra ceramic gasket seals.',
          role: 'user',
          match_start: 12,
          match_end: 26,
        },
      },
      {
        session: 'release',
        workspace: '/workspace',
        title: 'Release notes',
        archived: false,
        updated_at_ms: 2,
        title_matched: false,
        excerpt: {
          text: 'Use the ceramic gasket.',
          role: 'assistant',
          match_start: 8,
          match_end: 22,
        },
      },
      {
        session: 'archived-body',
        workspace: '/workspace',
        title: 'Old release',
        archived: true,
        updated_at_ms: 1,
        title_matched: false,
        excerpt: {
          text: 'Archived ceramic gasket note.',
          role: 'assistant',
          match_start: 9,
          match_end: 23,
        },
      },
    ],
    errors: [],
    has_more: false,
    generation: params.generation ?? 0,
    cancelled: false,
  });
  const input = await openSearch(page, app);
  await input.fill('ceramic gasket');
  // Title hit appears immediately; body hit joins after debounce, deduplicated, live-only.
  await expect(rows(page)).toHaveCount(2);
  await expect(rows(page).filter({ hasText: 'Old release' })).toHaveCount(0);
  const releaseRow = rows(page).filter({ hasText: 'Release notes' });
  await expect(releaseRow.locator('.conversation-search-excerpt')).toHaveText('Use the ceramic gasket.');
  await expect(releaseRow.locator('.conversation-search-excerpt strong')).toHaveText('ceramic gasket');
  // Navigate to the body-only hit with keyboard and open it.
  await input.press('ArrowDown');
  await expect(page.locator('.conversation-row.search-selected')).toContainText('Release notes');
  await input.press('Enter');
  await expect.poll(() => app.requests.some(r => r.method === 'session.load' && r.params.session === 'release')).toBe(true);
  expect(app.requests.some(r =>
    r.method === 'session.search' &&
    r.params.include_archived === false &&
    r.params.include_titles === false,
  )).toBe(true);
});

test('stale body search replies are discarded and failures stay distinct from zero matches', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.liveSessions = [
    { id: 'release', title: 'Release notes', updated_at_ms: 2 },
    { id: 'title-hit', title: 'Gasket spec', updated_at_ms: 1 },
  ];
  let firstCall = true;
  app.rpcDelays.set('session.search', 250);
  app.sessionSearchHandler = params => {
    if (firstCall) {
      firstCall = false;
      return {
        hits: [
          {
            session: 'release',
            workspace: '/workspace',
            title: 'Release notes',
            archived: false,
            updated_at_ms: 2,
            title_matched: false,
            excerpt: {
              text: 'Stale ceramic match.',
              role: 'assistant',
              match_start: 6,
              match_end: 13,
            },
          },
        ],
        errors: [],
        has_more: false,
        generation: params.generation ?? 0,
        cancelled: false,
      };
    }
    return {
      hits: [],
      errors: [],
      has_more: false,
      generation: params.generation ?? 0,
      cancelled: false,
      body_error: {
        code: 'rg_unavailable',
        message: 'cli/rg unavailable on host',
      },
    };
  };
  const input = await openSearch(page, app);
  await input.fill('ceramic');
  await expect.poll(() => app.requests.some(r => r.method === 'session.search' && r.params.query === 'ceramic')).toBe(true);
  // Immediately change the query before the first reply returns.
  await input.fill('gasket');
  await expect.poll(() => app.requests.some(r => r.method === 'session.cancel_search')).toBe(true);
  // Error alert appears instead of "No matching conversations", while title hit remains visible and stale hit is discarded.
  await expect(page.locator('.sidebar-search-status.error')).toContainText('cli/rg unavailable on host');
  await expect(rows(page)).toHaveCount(1);
  await expect(rows(page)).toContainText('Gasket spec');
  await expect(page.getByText('No matching conversations')).toHaveCount(0);
  // Chat mode shows Cloud title-only coverage notice and does not issue host session.search.
  const searchCountBeforeChat = app.requests.filter(r => r.method === 'session.search').length;
  await page.getByRole('button', { name: 'Chat', exact: true }).click();
  await input.fill('gasket');
  await expect(page.locator('.sidebar-search-status.coverage')).toContainText('Searching titles only (Cloud)');
  await page.waitForTimeout(250);
  expect(app.requests.filter(r => r.method === 'session.search').length).toBe(searchCountBeforeChat);
});
