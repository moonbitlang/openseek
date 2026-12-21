import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

function setup(page) {
  const app = new DesktopBrowserHarness(page);
  let generation = 1;
  let requests = [{
    id: 'question-1',
    session: 'session-1',
    questions: [
      { id: 'approach', title: 'Which approach should we use?', options: ['Small change', 'Full redesign'] },
      { id: 'details', title: 'Any details?\n<script>plain text</script>' },
    ],
  }, {
    id: 'question-2', session: 'session-1', questions: [{ id: 'extra', title: 'Anything else?' }],
  }];
  const snapshot = () => ({ generation, requests });
  app.mockRpc({
    'user_questions.list': () => snapshot(),
    'user_questions.answer': request => {
      expect(request.params.session).toBe('session-1');
      requests = requests.filter(item => item.id !== request.params.id);
      generation++;
      app.notify('user_questions.changed', snapshot());
      return snapshot();
    },
  });
  return app;
}

test('custom answer Shift+Enter inserts a line, IME Enter stays put, and Enter advances and submits', async ({ page }) => {
  const app = setup(page);
  await app.install();
  await app.goto();
  await app.openSession();
  const card = page.locator('.user-question-card');
  const input = card.locator('textarea');
  await input.fill('First line');
  await expect(card.locator('.user-question-actions').getByRole('button')).toBeEnabled();
  await input.press('End');
  await input.press('Shift+Enter');
  await input.press('x');
  await expect(input).toHaveValue('First line\nx');
  for (const title of ['Which approach should we use?', 'Any details?']) {
    await expect(card).toContainText(title);
    await expect(card.locator('.user-question-actions').getByRole('button')).toBeEnabled();
    await input.dispatchEvent('keydown', { key: 'Enter', code: 'Enter', isComposing: true });
    await expect(card).toContainText(title);
    expect(app.requests.filter(r => r.method === 'user_questions.answer')).toHaveLength(0);
    if (title === 'Which approach should we use?') {
      await expect(input).toHaveValue('First line\nx');
      await input.press('Enter');
      await expect(card).toContainText('Any details?');
      await expect(input).toBeFocused();
      await input.fill('Keep keyboard support.');
    }
  }
  await input.press('Enter');
  await expect(card).toContainText('Anything else?');
  await input.fill('One more detail');
  await expect(card.locator('.user-question-actions').getByRole('button')).toBeEnabled();
  await input.press('Enter');
  await expect(card).toHaveCount(0);
  expect(app.requests.filter(r => r.method === 'user_questions.answer').map(r => r.params)).toEqual([
    { id: 'question-1', session: 'session-1', answers: { approach: 'First line\nx', details: 'Keep keyboard support.' } },
    { id: 'question-2', session: 'session-1', answers: { extra: 'One more detail' } },
  ]);
});
