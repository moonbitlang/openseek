import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const oldSource = '///|\npub fn retry_delay(attempt : Int) -> Int {\n  500 * attempt\n}\n\n///|\npub fn max_retries() -> Int {\n  3\n}\n';
const newSource = oldSource.replace('500 *', '250 *').replace('  3\n', '  5\n');
const prURL = 'https://github.com/owner/project/pull/42';
const head = 'b'.repeat(40);
const makeComment = (id, body_html, canDelete = false) => ({ id, body_html, url: `${prURL}#discussion_r${id}`, author: 'reviewer', created_at: '2026-09-20T08:15:00Z', can_delete: canDelete });
const makeThread = (id, side, line) => ({ id, path: 'src/main.mbt', side, line, original_line: line, resolved: false, outdated: false, can_reply: true, can_resolve: true, can_unresolve: false, comments: [makeComment(`${id === 'left' ? 6 : 5}000000001`, side === 'LEFT' ? 'Should we keep the original delay?' : 'Could we add <strong>coverage</strong> for the new limit?')] });

async function openComments(page, { unchangedTail = '' } = {}) {
  const app = new DesktopBrowserHarness(page);
  app.gitFilesByRevision[app.gitBaseline]['src/main.mbt'] = oldSource + unchangedTail;
  app.workingFiles['src/main.mbt'] = newSource + unchangedTail;
  const fixture = { open: true, threads: [makeThread('right', 'RIGHT', 8), makeThread('left', 'LEFT', 3)], failure: undefined };
  app.mockRpc({
    'github.checkout_status': () => ({ branch: 'codex/browser-fixture', pull_request_url: prURL, has_open_pull_request: fixture.open }),
    'github.list': request => ({
      repository: 'owner/project', repository_url: 'https://github.com/owner/project', has_more: false,
      items: request.params.kind === 'issues' ? [] : [{ number: 42, title: 'Current PR', url: prURL, draft: false }],
    }),
    'github.review': () => ({
      status: 'ok',
      review: {
        url: prURL, head, base: app.gitBaseline, threads: fixture.threads,
        commentable: [{ path: 'src/main.mbt', left_lines: [3, 8], right_lines: Array.from({ length: 9 }, (_, i) => i + 1) }],
      },
    }),
    'github.review_file': request => {
      const path = request.params.path;
      return { status: 'ok', file: { path, original: app.gitFilesByRevision[app.gitBaseline][path], modified: app.workingFiles[path] } };
    },
    'github.review_mutate': request => {
      if (fixture.failure) return { status: 'error', message: fixture.failure };
      const action = request.params.action;
      if (action.kind === 'reply') fixture.threads.find(t => t.comments[0].id === action.comment).comments.push(makeComment('7000000001', action.body, true));
      if (action.kind === 'post') fixture.threads.push({ ...makeThread('posted', action.side, action.line), comments: [makeComment('8000000001', action.body, true)] });
      if (action.kind === 'delete') fixture.threads.forEach(t => { t.comments = t.comments.filter(c => c.id !== action.comment); });
      if (action.kind === 'resolve') Object.assign(fixture.threads.find(t => t.id === action.thread), { resolved: action.resolved, can_resolve: !action.resolved, can_unresolve: action.resolved });
      return { status: 'ok' };
    },
  });
  await app.install();
  await app.goto();
  await app.openSession();
  await app.openReview();
  await page.locator('.panel-expand').click();
  await page.locator('#review-changes-body').locator('[data-path="src/main.mbt"]').click();
  await page.locator('[data-diff-mode="line"]').click();
  await page.locator('.github-review-controls').getByRole('switch').click();
  await expect(page.locator('.github-review-inline-block [data-thread-id="right"]')).toBeVisible();
  return { app, fixture };
}

test('inline discussions work across Line, Token and Tree with shared reply, resolve and delete actions', async ({ page }) => {
  const { app } = await openComments(page);
  const right = page.locator('.github-review-inline-block [data-thread-id="right"]');
  await expect(right.locator('strong').filter({ hasText: 'coverage' })).toBeVisible();
  for (const mode of ['Line', 'Token', 'Tree']) {
    await page.locator(`[data-diff-mode="${mode.toLowerCase()}"]`).click();
    const editor = page.locator(mode === 'Line' ? '#diff-editor-host' : `.semantic-review[data-mode="${mode.toLowerCase()}"]`);
    await expect(editor).toBeVisible();
    await expect(right).toBeVisible();
    await expect(page.locator('.github-review-inline-block [data-thread-id="left"]')).toBeVisible();
    const changedLine = editor.locator('.moonbit-diff-editor-modified .view-line').filter({ hasText: /250.*attempt/ });
    await changedLine.hover();
    const pane = editor.locator('.moonbit-diff-editor-modified').filter({ hasText: /250.*attempt/ });
    const feedbackGlyph = pane.locator('.agent-feedback-glyph.line-hover');
    await expect(feedbackGlyph).toBeHidden();
    const toggle = page.locator('.github-review-controls').getByRole('switch');
    await toggle.click();
    await expect(right).toHaveCount(0);
    await changedLine.hover();
    await expect(feedbackGlyph).toBeVisible();
    await feedbackGlyph.click();
    const feedback = pane.getByRole('textbox', { name: 'Feedback', exact: true });
    await expect(feedback).toBeVisible();
    await feedback.fill('Local feedback is available with GitHub comments off.');
    await feedback.press('Escape');
    await changedLine.click();
    await toggle.click();
    await expect(right).toBeVisible();
    await changedLine.hover();
    await expect(feedbackGlyph).toBeHidden();
    if (mode !== 'Line') {
      // Semantic comment actions preserve the full-file coordinate allowed by GitHub.
      await editor.locator('.moonbit-diff-editor-original .view-line').filter({ hasText: /^\s*3\s*$/ }).hover();
      await editor.getByRole('button', { name: 'Add line comment', exact: true }).click();
      const input = page.getByRole('textbox', { name: 'Write a comment', exact: true });
      await input.fill(`Coordinate QA in ${mode}`);
      await expect.poll(() => page.evaluate(url => JSON.parse(localStorage.getItem(`seekmoon.github-comment-drafts.v1:${url}`) || '[]'), prURL))
        .toEqual([{ target: { kind: 'line', path: 'src/main.mbt', side: 'LEFT', line: 8, head }, body: `Coordinate QA in ${mode}` }]);
      await page.locator('.github-review-inline-block').filter({ has: input }).getByRole('button', { name: 'Cancel', exact: true }).click();
    }
  }
  const reply = right.getByRole('textbox');
  await reply.click();
  await reply.pressSequentially('I will cover the last attempt.');
  await expect(reply).toBeFocused();
  expect(app.requests.filter(r => r.method === 'github.review_mutate')).toHaveLength(0);
  await expect.poll(() => page.evaluate(url => JSON.parse(localStorage.getItem(`seekmoon.github-comment-drafts.v1:${url}`) || '[]')[0]?.body, prURL)).toBe('I will cover the last attempt.');
  await right.locator('.github-review-send').click();
  await expect(right.getByText('I will cover the last attempt.', { exact: true })).toBeVisible();
  await expect(reply).toHaveValue('');
  const resolve = right.locator('.github-review-resolve');
  await resolve.click();
  await expect(reply).toBeHidden();
  await right.locator('.github-review-resolved-toggle').click();
  await resolve.click();
  const own = right.locator('[data-comment-id="7000000001"]');
  await own.getByRole('button', { name: 'Delete comment', exact: true }).click();
  await own.getByRole('button', { name: 'Delete', exact: true }).click();
  await expect(own).toHaveCount(0);
  const actions = app.requests.filter(r => r.method === 'github.review_mutate').map(r => r.params.action);
  expect(actions.map(action => action.kind)).toEqual(['reply', 'resolve', 'resolve', 'delete']);
  expect(actions.filter(action => action.kind === 'resolve').map(action => action.resolved)).toEqual([true, false]);
});

test('comment actions follow GitHub patch lines and local line drafts survive reload, failures and layout changes', async ({ page }) => {
  const { app, fixture } = await openComments(page, {
    unchangedTail: Array.from({ length: 24 }, (_, i) => `// untouched ${i + 1}\n`).join(''),
  });
  const editor = page.locator('#diff-editor-host');
  const add = editor.getByRole('button', { name: 'Add line comment', exact: true });
  // Comment actions use GitHub patch lines and exclude missing or unchanged sides.
  await editor.locator('.moonbit-diff-editor-original .view-line').filter({ hasText: /pub.*fn.*retry_delay/ }).hover();
  await expect(add).toBeHidden();
  await editor.locator('.moonbit-diff-editor-original .view-line').filter({ hasText: /500.*attempt/ }).hover();
  await expect(add).toBeVisible();
  await editor.locator('.moonbit-diff-editor-modified .view-line').filter({ hasText: /pub.*fn.*retry_delay/ }).hover();
  await expect(add).toBeVisible();
  await page.mouse.wheel(0, 1200);
  await editor.locator('.moonbit-diff-editor-modified .view-line').filter({ hasText: /^\/\/\s+untouched\s+24$/ }).hover();
  await expect(add).toBeHidden();
  await page.mouse.wheel(0, -1200);
  expect(app.requests.filter(r => r.method === 'github.review_mutate')).toEqual([]);

  const modified = editor.locator('.moonbit-diff-editor-modified');
  await modified.locator('.view-line').filter({ hasText: /250.*attempt/ }).hover();
  await expect(add).toBeVisible();
  await add.click();
  let input = page.getByRole('textbox', { name: 'Write a comment' });
  await expect(input).toBeVisible();
  await expect(input).toBeFocused();
  await input.fill('Please test the delay too.');
  const draft = page.locator('.github-review-inline-block').filter({ has: input });
  fixture.failure = 'GitHub rejected this request. Your draft is kept.';
  await draft.locator('.github-review-send').click();
  await expect(page.getByRole('alert').filter({ hasText: fixture.failure })).toBeVisible();
  await expect(input).toHaveValue('Please test the delay too.');
  await page.locator('[data-layout="inline"]').click();
  await expect(input).toHaveValue('Please test the delay too.');
  await page.reload();
  await app.openSession();
  await app.openReview();
  await page.locator('#review-changes-body').locator('[data-path="src/main.mbt"]').click();
  await page.locator('[data-diff-mode="line"]').click();
  await page.locator('.github-review-controls').getByRole('switch').click();
  input = page.getByRole('textbox', { name: 'Write a comment' });
  await expect(input).toHaveValue('Please test the delay too.');
  fixture.failure = undefined;
  await page.locator('.github-review-inline-block').filter({ has: input }).locator('.github-review-send').click();
  await expect(page.getByText('Please test the delay too.', { exact: true })).toBeVisible();
  const posted = app.requests.filter(r => r.method === 'github.review_mutate').at(-1).params;
  expect(posted.url).toBe(prURL);
  expect(posted.action).toEqual({ kind: 'post', path: 'src/main.mbt', side: 'RIGHT', line: 3, body: 'Please test the delay too.', head });
  expect(await page.evaluate(url => localStorage.getItem(`seekmoon.github-comment-drafts.v1:${url}`), prURL)).toBeNull();
});

