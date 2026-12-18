import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function openReview(page, app) {
  await app.install();
  await app.goto();
  await app.openSession();
  await app.openReview();
  await page.locator('#review-changes-body').locator('[data-path="src/main.mbt"]').click();
}

const contextButtons = page => page.locator('[data-hunk-action="context"]:visible');

async function clickHunkContext(page, button = contextButtons(page).first()) {
  await expect(async () => {
    await expect(button).toBeVisible();
    const bounds = await button.evaluate(node =>
      node.closest('.moonbit-diff-hunk-action').getBoundingClientRect().toJSON());
    // File switches can replace the hunk after it becomes visible. Re-read its
    // geometry on retry, then hover the code beneath the overlay.
    await page.mouse.move(bounds.x + bounds.width * 0.7, bounds.y + Math.min(bounds.height / 2, 8));
    await button.click({ timeout: 250 });
  }).toPass({ timeout: 5000 });
}

async function switchLanguage(page, locale) {
  await page.evaluate(tag => {
    Object.defineProperty(navigator, 'languages', { configurable: true, value: [tag] });
    window.dispatchEvent(new Event('languagechange'));
  }, locale);
  await expect(page.locator('html')).toHaveAttribute('lang', locale);
}

async function waitForGitRefresh(app) {
  const polls = () => app.requests.filter(request => request.method === 'git.changes').length;
  const previous = polls();
  // The next poll starts only after the previous response has settled. Wait
  // through two polls so assertions cannot race the first response's render.
  await expect.poll(polls, { timeout: 10000 }).toBeGreaterThan(previous + 1);
}

test('review hunk context stays independent and sends only selected snapshots', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  const old = ['fn first() -> Int {', '  1', '}', ...Array(24).fill(''), 'fn second() -> Int {', '  2', '}', ''].join('\n');
  app.gitFilesByRevision[app.gitBaseline]['src/main.mbt'] = old;
  app.workingFiles['src/main.mbt'] = old.replace('  1', '  100').replace('  2', '  200');
  await openReview(page, app);
  const first = contextButtons(page).first();
  // Ordinary context toggles stay free of menu state after outside focus and pointer events.
  const composer = page.locator('#task');
  async function assertNoMenuState(pressed) {
    await expect(first).toHaveAttribute('aria-pressed', String(pressed));
    await composer.focus();
    await expect(first).not.toHaveAttribute('aria-haspopup');
    await expect(first).not.toHaveAttribute('aria-expanded');
    await composer.click();
    await expect(first).not.toHaveAttribute('aria-expanded');
  }
  await assertNoMenuState(false);
  await clickHunkContext(page, first);
  await expect(first).toHaveAttribute('aria-pressed', 'true');
  await expect(first).toBeFocused();
  await assertNoMenuState(true);
  const viewed = page.locator('[data-hunk-action="viewed"]:visible').first();
  await expect(viewed).toHaveAttribute('aria-pressed', 'false');
  await viewed.click();
  await expect(first).toHaveAttribute('aria-pressed', 'true');
  const chip = page.locator('.composer-changes .changes-chip .mention-jump');
  await expect(chip).toBeVisible();
  await composer.fill('Extract the selected change');
  await chip.click();
  const popup = page.locator('.changes-context [role="dialog"]');
  await expect(popup).toBeVisible();
  await expect(popup.locator('.changes-preview')).toContainText('100');
  await expect(popup.locator('.changes-preview')).not.toContainText('200');
  const selectedPreview = await popup.locator('.editor-diff-source').allTextContents();

  // Selected changes retain their preview during live language switching.
  const originalLabel = await popup.getAttribute('aria-label');
  await switchLanguage(page, 'ja');
  await expect(popup).toBeVisible();
  await expect(popup).toHaveAccessibleName(/\S/);
  await expect(popup).not.toHaveAccessibleName(originalLabel);
  await expect(popup.getByRole('region')).toHaveAccessibleName(/src\/main\.mbt/);
  await expect(popup.locator('.editor-diff-source')).toHaveText(selectedPreview);
  await switchLanguage(page, 'en');
  await expect(popup).toHaveAccessibleName(originalLabel);

  await popup.locator('.changes-open').click();
  await expect(popup).toBeHidden();
  await expect(first).toHaveAttribute('aria-pressed', 'true');
  await chip.click();
  await page.keyboard.press('Escape');
  await expect(popup).toBeHidden();
  await chip.click();
  await popup.locator('.changes-remove').click();
  await expect(chip).toHaveCount(0);
  await assertNoMenuState(false);
  await expect(composer).toHaveValue('Extract the selected change');
  await clickHunkContext(page, first);
  await expect(chip).toBeVisible();
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(request => request.method === 'agent.start')?.params.task).toContain('<review_changes workspace=');
  const prompt = app.requests.find(request => request.method === 'agent.start').params.task;
  expect(prompt).toContain('Extract the selected change');
  expect(prompt).toContain(`<review_changes workspace="/workspace" base="${app.gitBaseline}">`);
  expect(prompt).toMatch(/<file path="src\/main\.mbt" version="[a-f0-9]{64}">/);
  expect(prompt).toContain('<hunk>\n<original lines="2">\n  1\n</original>\n<modified lines="2">\n  100\n</modified>\n</hunk>');
  expect(prompt).not.toContain('\n  200\n');
  await expect(chip).toHaveCount(0);
  await expect(first).toHaveAttribute('aria-pressed', 'false');
  const event = {
    sequence: 18,
    item: { kind: 'user', payload: {
      content: prompt,
      submission_id: app.requests.find(request => request.method === 'agent.start').params.submission_id,
    } },
  };
  app.notify('session.event', {
    session: 'session-1', session_root: '/workspace/.openseek', sequence: event.sequence, event,
  });
  const sentChip = page.locator('.user-bubble .changes-chip .mention-jump');
  await expect(sentChip).toBeVisible();
  await sentChip.click();
  await expect(popup.locator('.editor-diff-source')).toHaveText(selectedPreview);
  await expect(popup.locator('.changes-remove')).toHaveCount(0);
  await popup.locator('.changes-open').click();
  await expect(popup).toBeHidden();
  await expect(first).toHaveAttribute('aria-pressed', 'false');
  // Reload from the persisted message text, without any composer state.
  app.sessionEvents = [
    app.sessionEvents[0],
    { sequence: 2, item: { kind: 'user', payload: { content: prompt } } },
  ];
  await page.reload();
  await app.openSession();
  await sentChip.click();
  await expect(popup.locator('.editor-diff-source')).toHaveText(selectedPreview);
  await expect(popup.locator('.changes-remove')).toHaveCount(0);
  await page.keyboard.press('Escape');
  await expect(sentChip).toBeFocused();
  // A fresh session has no Review inventory yet. The saved message must be
  // enough to open and load the review without visiting the panel first.
  await expect(contextButtons(page)).toHaveCount(0);
  const changesRequests = app.requests.filter(request => request.method === 'git.changes').length;
  await sentChip.click();
  await popup.locator('.changes-open').click();
  await expect(popup).toBeHidden();
  await expect(first).toHaveAttribute('aria-pressed', 'false');
  await expect(page.locator('.notification')).toHaveCount(0);
  expect(app.requests.filter(request => request.method === 'git.changes').length).toBeGreaterThan(changesRequests);
});

test('review context survives regrouping and a partial group changes only on explicit action', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  // Line groups nearby edits together; semantic sections split the functions.
  const old = 'fn first() -> Int { 1 }\n\nfn second() -> Int { 2 }\n';
  app.gitFilesByRevision[app.gitBaseline]['src/main.mbt'] = old;
  app.workingFiles['src/main.mbt'] = old.replace('{ 1 }', '{ 10 }').replace('{ 2 }', '{ 20 }');
  await openReview(page, app);
  await page.locator('[data-diff-mode="token"]').click();
  await expect(contextButtons(page)).toHaveCount(2);
  await clickHunkContext(page);
  await expect(contextButtons(page).first()).toHaveAttribute('aria-pressed', 'true');
  await expect(contextButtons(page).last()).toHaveAttribute('aria-pressed', 'false');
  await page.locator('[data-diff-mode="line"]').click();
  await expect(contextButtons(page)).toHaveCount(1);
  await expect(contextButtons(page)).toHaveAttribute('aria-pressed', 'mixed');
  await page.locator('.composer-changes .changes-chip .mention-jump').click();
  const popup = page.locator('.changes-context [role="dialog"]');
  await expect(popup).toContainText('10');
  await expect(popup.locator('.changes-preview')).not.toContainText('20');
  await page.keyboard.press('Escape');
  // Dismissal restores focus in an after-render command. Finish that transition
  // before opening the hunk menu, whose outside-focus listener would close it.
  await expect(popup).toBeHidden();
  await expect(page.locator('.composer-changes .changes-chip .mention-jump')).toBeFocused();
  await clickHunkContext(page, contextButtons(page));
  await expect(page.getByRole('menuitem', { name: 'Add remaining changes' })).toBeVisible();
  await waitForGitRefresh(app);
  await expect(contextButtons(page)).toHaveAttribute('aria-expanded', 'true');
  await expect(page.getByRole('menuitem', { name: 'Add remaining changes' })).toBeVisible();
  await page.keyboard.press('ArrowDown');
  await expect(page.getByRole('menuitem', { name: 'Add remaining changes' })).toBeFocused();
  await waitForGitRefresh(app);
  await expect(page.getByRole('menuitem', { name: 'Add remaining changes' })).toBeFocused();
  await page.keyboard.press('Enter');
  await expect(contextButtons(page)).toHaveAttribute('aria-pressed', 'true');
  await expect(contextButtons(page)).toBeFocused();
  await page.locator('[data-diff-mode="tree"]').click();
  await expect(contextButtons(page)).toHaveCount(2);
  for (const button of await contextButtons(page).all()) await expect(button).toHaveAttribute('aria-pressed', 'true');
  await clickHunkContext(page, contextButtons(page).last());
  await page.locator('[data-diff-mode="line"]').click();
  await expect(contextButtons(page)).toHaveCount(1);
  await expect(contextButtons(page)).toHaveAttribute('aria-pressed', 'mixed');
  await clickHunkContext(page, contextButtons(page));
  await page.locator('#task').focus();
  await expect(contextButtons(page)).toHaveAttribute('aria-expanded', 'false');
  await expect(page.getByRole('menuitem', { name: 'Remove included changes' })).toBeHidden();
  await clickHunkContext(page, contextButtons(page));
  await page.locator('#task').dispatchEvent('pointerdown');
  await expect(contextButtons(page)).toHaveAttribute('aria-expanded', 'false');
  await expect(page.getByRole('menuitem', { name: 'Remove included changes' })).toBeHidden();
  await clickHunkContext(page, contextButtons(page));
  await page.getByRole('menuitem', { name: 'Remove included changes' }).click();
  await expect(page.locator('.composer-changes .changes-chip')).toHaveCount(0);
  await expect(contextButtons(page)).toHaveAttribute('aria-pressed', 'false');
});

test('saved message changes keep independent disclosures and immutable previews', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  const selection = (file, oldText, newText, oldLine = 8, newLine = 9) => `<file path="${file}" version="saved-comparison">\n<hunk>\n<original lines="${oldLine}">\n${oldText}\n</original>\n<modified lines="${newLine}">\n${newText}\n</modified>\n</hunk>\n</file>`;
  const prompt = (task, selections) => `${task}\n\n<user_mentions>\n<review_changes workspace="/workspace">\n${
    selections.join('\n\n')
  }\n</review_changes>\n</user_mentions>`;
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: prompt('Show the browser fixture first snapshot', [
      selection('src/main.mbt', 'let old_value = 1', 'let saved_value = 2'),
      selection('deleted/file.txt', 'saved removed text', 'saved replacement text'),
      selection('src/main.mbt', 'let later = 3', 'let later = 4', 20, 21),
    ]) } } },
    { sequence: 2, item: { kind: 'user', payload: { content: prompt('Second snapshot', [
      selection('src/main.mbt', 'let old_value = 10', 'let another_value = 20'),
    ]) } } },
    { sequence: 3, item: { kind: 'user', payload: { content: `Third saved snapshot

<user_mentions>
<review_changes workspace="/workspace">
<file path="notes.txt" version="saved-comparison">
<hunk>
<original lines="8">
<before> & old
</original>
<original lines="12">
last removed
</original>
<modified lines="9">
<after> & new
</modified>
<modified lines="15">
last added
</modified>
</hunk>
</file>
</review_changes>
</user_mentions>` } } },
  ];
  // Current files intentionally do not contain the saved text.
  app.workingFiles['src/main.mbt'] = 'fn main { println("current workspace") }\n';
  await app.install();
  await app.goto();
  await app.openSession();
  const chips = page.locator('.user-bubble .changes-chip .mention-jump');
  await expect(chips).toHaveCount(3);
  await chips.first().click();
  const popup = page.locator('.changes-context [role="dialog"]');
  await expect(popup).toContainText('let saved_value = 2');
  await expect(popup).not.toContainText('current workspace');
  await expect(popup.getByRole('region')).toHaveCount(3);
  for (const name of [/src\/main\.mbt\D+8\D+9/, /src\/main\.mbt\D+20\D+21/, /deleted\/file\.txt\D+8\D+9/]) {
    await expect(popup.getByRole('region', { name })).toBeVisible();
  }
  const mainFile = popup.getByTitle('src/main.mbt', { exact: true });
  await mainFile.click();
  await expect(mainFile).toHaveAttribute('aria-expanded', 'false');
  await switchLanguage(page, 'ja');
  await expect(popup).toBeVisible();
  await expect(mainFile).toHaveAttribute('aria-expanded', 'false');
  await switchLanguage(page, 'en');
  await chips.nth(1).click();
  await expect(page.locator('.changes-context [role="dialog"]')).toHaveCount(1);
  await expect(popup.locator('.changes-preview')).toContainText('let another_value = 20');
  await chips.first().click();
  await expect(mainFile).toHaveAttribute('aria-expanded', 'false');
  await mainFile.click();
  await expect(popup).toContainText('let saved_value = 2');
  await page.locator('#task').click();
  await expect(popup).toBeHidden();
  await chips.first().click();
  await popup.locator('.changes-close').click();
  await expect(popup).toBeHidden();
  await expect(chips.first()).toBeFocused();

  // Saved change excerpts preserve discontinuous coordinates and literal source.
  await chips.nth(2).click();
  const preview = popup.locator('.editor-diff-preview');
  for (const [line, source] of [[8, '<before> & old'], [12, 'last removed'], [9, '<after> & new'], [15, 'last added']]) {
    const row = preview.locator('.editor-diff-row').filter({ hasText: source });
    await expect(row.locator('.editor-diff-number')).toHaveText(String(line));
  }
  await expect(preview.locator('before, after')).toHaveCount(0);
});

test('queued save consumes only the submitted part of a merged review selection', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.hostSettings.followup_behavior = 'queue';
  const old = ['fn first() -> Int {', '  1', '}', ...Array(24).fill(''), 'fn second() -> Int {', '  2', '}', ''].join('\n');
  app.gitFilesByRevision[app.gitBaseline]['src/main.mbt'] = old;
  app.workingFiles['src/main.mbt'] = old.replace('  1', '  100').replace('  2', '  200');
  await openReview(page, app);
  const composer = page.locator('#task');
  await composer.fill('Start a turn');
  await page.locator('#send').click();
  await composer.fill('Queued message');
  await composer.press('Enter');
  await page.locator('.queued-input-row').getByTitle('Edit', { exact: true }).click();
  await expect(composer).toHaveValue('Queued message');
  await clickHunkContext(page, contextButtons(page).first());
  let heldRequest;
  app.onRpc('agent.queue', (request, next) => {
    if (request.params.action === 'edit') {
      heldRequest = request;
      return new Promise(() => {});
    }
    return next();
  });
  await page.locator('#send').click();
  await expect.poll(() => heldRequest?.id).toBeDefined();
  await expect(composer).toBeDisabled();
  await clickHunkContext(page, contextButtons(page).nth(1));
  await expect(contextButtons(page).nth(1)).toHaveAttribute('aria-pressed', 'true');
  expect(heldRequest.params.text).toContain('\n  100\n');
  expect(heldRequest.params.text).not.toContain('\n  200\n');
  app.socket.send(JSON.stringify({ jsonrpc: '2.0', id: heldRequest.id, result: { accepted: true } }));
  await expect(composer).toBeEnabled();
  await expect(composer).toHaveValue('');
  await expect(contextButtons(page).first()).toHaveAttribute('aria-pressed', 'false');
  await expect(contextButtons(page).nth(1)).toHaveAttribute('aria-pressed', 'true');
  await page.locator('.composer-changes .changes-chip .mention-jump').click();
  const preview = page.locator('.changes-context [role="dialog"]').locator('.changes-preview');
  await expect(preview).toContainText('200');
  await expect(preview).not.toContainText('100');
  await page.keyboard.press('Escape');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.filter(r => r.method === 'agent.queue' && r.params.action === 'add').length).toBe(2);
  const next = app.requests.filter(r => r.method === 'agent.queue' && r.params.action === 'add')[1];
  expect(next.params.text).toContain('\n  200\n');
  expect(next.params.text).not.toContain('\n  100\n');
});
