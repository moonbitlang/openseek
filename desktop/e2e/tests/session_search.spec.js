import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function openSearch(page, app) {
  await app.install();
  await app.goto();
  const input = page.getByRole('textbox', { name: 'Search conversations', exact: true });
  await input.focus();
  return input;
}

// Folded sections, projects and sub-runs keep their rows mounted. Count only
// titles exposed to the reader, including while the content box animates.
const rows = page => page.locator(
  'aside .sidebar-group-content .conversation-open',
).and(page.getByRole('button'));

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
  const project = page.locator('[data-project-root="/workspace"]');
  const header = project.getByRole('button', { name: 'workspace', exact: true });
  await header.hover();
  await expect(project.getByTestId('new-project-conversation')).toBeVisible();
  await input.fill('ceramic gasket');
  // Title hit appears immediately; body hit joins after debounce, deduplicated, live-only.
  await expect(rows(page)).toHaveCount(2);
  await header.hover();
  await expect(project.getByTestId('new-project-conversation')).toBeHidden();
  await expect(rows(page).filter({ hasText: 'Old release' })).toHaveCount(0);
  const releaseRow = rows(page).filter({ hasText: 'Release notes' });
  await expect(releaseRow.locator('.conversation-search-excerpt')).toHaveText('Use the ceramic gasket.');
  // Navigate to the body-only hit with keyboard and open it.
  await input.press('ArrowDown');
  await input.press('Enter');
  await expect.poll(() => app.requests.some(r => r.method === 'session.load' && r.params.session === 'release')).toBe(true);
  expect(app.requests.some(r =>
    r.method === 'session.search' &&
    r.params.include_archived === false &&
    r.params.include_titles === false,
  )).toBe(true);
});
