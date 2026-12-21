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

