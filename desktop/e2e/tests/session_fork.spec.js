import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const event = (sequence, kind, payload) => ({ sequence, item: { kind, payload } });
const history = [
  event(1, 'user', { content: 'Explore the first approach.' }),
  event(2, 'assistant', { content: 'First answer.' }),
  event(3, 'terminal', { kind: 'finished', message: 'First answer.' }),
  event(4, 'user', { content: 'Explore another approach.' }),
  event(5, 'assistant', { content: 'Let me investigate.' }),
  event(6, 'terminal', { kind: 'finished', message: 'Second answer.' }),
  event(7, 'user', { content: 'Continue working.' }),
  event(8, 'assistant', { content: 'Still working.' }),
];

async function setup(page, events = history) {
  await page.addInitScript(() => localStorage.setItem('openseek.minimal_transcript', 'true'));
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = events;
  const sourceSessions = new Set(app.liveSessions.map(session => session.id));
  const replies = new Map();
  const forkOrEdit = request => {
    const session = 'fork-session';
    const title = request.params.source_title;
    const copied = events.filter(e => request.params.through != null && e.sequence <= request.params.through);
    if (request.method === 'session.edit') {
      copied.push(event((copied.at(-1)?.sequence ?? 0) + 1, 'user', { content: request.params.task }));
    }
    replies.set(session, copied);
    app.liveSessions.push({ id: session, title, updated_at_ms: 10 });
    if (request.method === 'session.edit') {
      app.liveSessions = app.liveSessions.filter(row => row.id !== request.params.session);
      app.notify('session.changed', { change: 'deleted', session: request.params.session, workspace: '/workspace' });
    }
    return { session, title };
  };
  app.mockRpc({
    'session.fork': forkOrEdit,
    'session.edit': forkOrEdit,
    'session.load': request => {
      // A newly created chat has no source history, including when the
      // post-send reload races the first render.
      const events = replies.get(request.params.session)
        ?? (sourceSessions.has(request.params.session) ? app.sessionEvents : []);
      return { session: { version: 1, id: request.params.session, events }, watermark: events.at(-1)?.sequence ?? 0, prediction: null };
    },
  });
  await app.install();
  await app.goto();
  await page.getByText('Rabbita browser fixture', { exact: true }).first().click();
  await expect(page.locator('#transcript')).toContainText('First answer.');
  return app;
}

test('minimal Fork uses the terminal boundary and opens an idle copy', async ({ page }) => {
  const app = await setup(page);
  const buttons = page.getByRole('button', { name: 'Fork from here', exact: true });
  app.rpcDelays.set('session.fork', 500);
  await buttons.first().focus();
  await page.keyboard.press('Enter');
  await expect(buttons.first()).toBeDisabled();
  await expect(buttons.last()).toBeDisabled();
  await expect(page.locator('#transcript')).toHaveAttribute('data-transcript-session', 'fork-session');
  await expect(buttons).toHaveCount(1);
  await expect(page.locator('#transcript')).not.toContainText('Second answer.');
  await expect(page.locator('#transcript')).not.toContainText('Still working.');
  await expect(page.locator('#task')).toBeFocused();
  expect(app.requests.filter(r => r.method === 'session.fork').map(r => r.params.through)).toEqual([3]);
  expect(app.requests.find(r => r.method === 'session.fork').params.source_title).toBe('Rabbita browser fixture');
  await expect(page.getByRole('button', { name: 'Rabbita browser fixture', exact: true })).toHaveCount(2);
  expect(app.requests.filter(r => r.method === 'agent.start')).toEqual([]);
});

test('minimal edit supports cancel, Escape, failed retry, and stays inline until Send', async ({ page }) => {
  const app = await setup(page);
  await page.locator('#task').fill('Keep my original draft');
  const original = page.locator('.conversation-row[title="session-1"]');
  const target = page.locator('.msg.user').filter({ hasText: 'Explore another approach.' });
  const editor = page.locator('.message-editor');
  const input = editor.getByRole('textbox', { name: 'Edit message', exact: true });

  // Cancel and Escape restore the original bubble without creating a conversation.
  for (const escape of [false, true]) {
    await target.getByRole('button', { name: 'Edit message', exact: true }).click();
    await input.fill('Unsent changes');
    if (escape) await input.press('Escape');
    else await editor.getByRole('button', { name: 'Cancel', exact: true }).click();
    await expect(editor).toHaveCount(0);
    await expect(target).toBeVisible();
    await expect(page.locator('#task')).toHaveValue('Keep my original draft');
  }
  expect(app.requests.filter(r => r.method === 'session.edit')).toHaveLength(0);

  await target.getByRole('button', { name: 'Edit message', exact: true }).click();
  await expect(input).toHaveValue('Explore another approach.');
  await expect(input).toBeFocused();
  await expect(original.locator('[aria-current]')).toHaveAttribute('aria-current', 'true');
  await expect(page.locator('#transcript')).toContainText('Second answer.');
  await expect(page.locator('#transcript')).toContainText('Still working.');
  await expect(page.locator('#task')).toHaveValue('Keep my original draft');
  expect(app.requests.filter(r => r.method === 'session.edit')).toHaveLength(0);
  await input.fill('Try my revised approach.');
  await input.press('End');
  await input.press('Shift+Enter');
  await input.press('x');
  await expect(input).toHaveValue('Try my revised approach.\nx');
  await expect(input).toBeFocused();
  await input.dispatchEvent('keydown', { key: 'Enter', isComposing: true });
  expect(app.requests.filter(r => r.method === 'session.edit')).toHaveLength(0);

  // A failed edit retains the edited text and later transcript for retry.
  app.rpcErrors.set('session.edit', 'Fork temporarily unavailable');
  await editor.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(page.getByText('Fork temporarily unavailable', { exact: false })).toBeVisible();
  await expect(input).toHaveValue('Try my revised approach.\nx');
  await expect(input).toBeEnabled();
  await expect(page.locator('#transcript')).toContainText('Second answer.');
  expect(app.requests.filter(r => r.method === 'session.edit')).toHaveLength(1);

  app.rpcErrors.delete('session.edit');
  app.rpcDelays.set('session.edit', 500);
  // Use the same Enter-to-send contract as the bottom composer.
  await input.focus();
  await input.press('Enter');
  await expect(input).toBeDisabled();
  await expect(page.locator('#transcript')).toContainText('Second answer.');
  await expect(page.locator('#transcript')).toHaveAttribute('data-transcript-session', 'fork-session');
  await expect.poll(() => app.requests.filter(r => r.method === 'session.edit').length).toBe(2);
  const sent = app.requests.filter(r => r.method === 'session.edit').at(-1);
  expect(sent.params.through).toBe(3);
  expect(sent.params.session).toBe('session-1');
  expect(sent.params.source_sequence).toBe(8);
  expect(sent.params.task).toBe('Try my revised approach.\nx');
  await expect(original).toHaveCount(0);
  await expect(page.locator('#task')).toHaveValue('');
  expect(app.requests.filter(r => r.method === 'agent.start')).toHaveLength(0);
});

test('editing an older message keeps keyboard focus while later answers stream', async ({ page }) => {
  const events = [...history];
  for (let turn = 0; turn < 12; turn += 1) {
    const sequence = 9 + turn * 3;
    events.push(event(sequence, 'terminal', { kind: 'finished', message: `Later answer ${turn}` }));
    events.push(event(sequence + 1, 'user', { content: `Later question ${turn}` }));
    events.push(event(sequence + 2, 'assistant', { content: `Later response ${turn}` }));
  }
  const app = await setup(page, events);
  const transcript = page.locator('#transcript');
  await transcript.evaluate(node => { node.scrollTop = 0; });
  const target = page.locator('.msg.user').filter({ hasText: 'Explore another approach.' });
  await target.getByRole('button', { name: 'Edit message', exact: true }).click();
  const editor = page.locator('.message-editor');
  await expect(editor.locator('textarea')).toBeFocused();
  const streamed = event(45, 'terminal', { kind: 'finished', message: 'New answer while editing' });
  app.sessionEvents = [...events, streamed];
  app.notify('session.event', { session: 'session-1', session_root: '/workspace/.openseek', sequence: 45, event: streamed });
  await expect(transcript).toContainText('New answer while editing');
  await expect(editor.locator('textarea')).toBeFocused();
  expect(app.requests.filter(r => r.method === 'session.edit')).toHaveLength(0);
});
