import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('Git history expands commits and opens an immutable historical diff', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await app.openSession();
  await app.openReview();

  await expect.poll(() => app.requests.find(request => request.method === 'git.history'))
    .toMatchObject({
      params: {
        session: 'session-1',
        workspace: '/workspace',
      },
    });
  const history = page.getByRole('tree', { name: 'Git commit history', includeHidden: true });
  const head = history.getByRole('treeitem', { name: /Cover Desktop Git flows/ });
  const merge = history.getByRole('treeitem', { name: /Merge fixture lanes/ });
  const parent = history.getByRole('treeitem', { name: /Add Review surface/ });
  await head.focus();
  await page.keyboard.press('ArrowDown');
  await expect(merge).toBeFocused();
  await page.keyboard.press('ArrowDown');
  await expect(parent).toBeFocused();
  await page.keyboard.press('Home');
  await expect(head).toBeFocused();
  await page.keyboard.press('Enter');

  await expect.poll(() => app.requests.find(request =>
    request.method === 'git.commit_changes' && request.params?.commit === app.gitHead))
    .toMatchObject({
      params: {
        session: 'session-1',
        workspace: '/workspace',
        commit: app.gitHead,
      },
    });
  await expect(head).toHaveAttribute('aria-expanded', 'true');
  const historicalMain = history.getByRole('treeitem', { name: /src\/main\.mbt/, includeHidden: true });
  await historicalMain.click();
  await expect(history).toBeVisible();
  await expect(historicalMain).toHaveAttribute('aria-current', 'page');

  await expect.poll(() => app.requests.filter(request =>
    request.method === 'git.original_file' &&
    request.params?.path === 'src/main.mbt' &&
    [app.gitMerge, app.gitHead].includes(request.params?.revision)).length)
    .toBe(2);
  await expect(page.locator('.editor-tab').filter({ hasText: 'main.mbt' })).toBeVisible();
  const breadcrumb = page.locator('.history-breadcrumb');
  await expect(breadcrumb.locator('.history-commit-crumb')).toHaveText('cccccccc');
  await expect(breadcrumb.locator('.crumb-file')).toHaveText('src/main.mbt');
  const algorithms = page.getByRole('toolbar', { name: 'Comparison algorithm' });
  await expect(algorithms.getByRole('button', { name: 'Token diff' })).toHaveAttribute(
    'aria-pressed',
    'true',
  );
  await expect(page.getByRole('button', { name: 'Ignore comments' })).toBeEnabled();
  await expect(page.getByRole('button', { name: 'Ignore tests' })).toBeEnabled();
});

test('transcript overview previews failed turns and jumps among mounted messages', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  const events = [
    {
      sequence: 1,
      ts: 1_781_144_351_123,
      item: {
        kind: 'user',
        payload: { content: 'Show the browser fixture: first question' },
      },
    },
    {
      sequence: 2,
      ts: 1_781_144_352_123,
      item: {
        kind: 'assistant',
        payload: {
          content: 'First answer before the task failed.',
          tool_calls: [{ id: 'failed-after-answer', name: 'shell', arguments: '{}' }],
        },
      },
    },
    {
      sequence: 3,
      ts: 1_781_144_353_123,
      item: {
        kind: 'tool_result',
        payload: {
          tool_call_id: 'failed-after-answer',
          tool_name: 'shell',
          content: 'fixture failure',
          is_error: true,
          brief: 'failed after answer',
        },
      },
    },
  ];
  events.push({
    sequence: 4,
    ts: 1_781_144_354_123,
    item: { kind: 'terminal', payload: { kind: 'failed', message: 'Task could not complete' } },
  });
  let sequence = 5;
  for (let turn = 2; turn <= 100; turn += 1) {
    events.push({
      sequence,
      ts: 1_781_144_350_123 + sequence * 1_000,
      item: {
        kind: 'user',
        payload: { content: `Question ${turn} keeps the overview rail scrollable` },
      },
    });
    sequence += 1;
    events.push({
      sequence,
      ts: 1_781_144_350_123 + sequence * 1_000,
      item: {
        kind: 'assistant',
        payload: { content: `Answer ${turn}` },
      },
    });
    sequence += 1;
  }
  app.sessionEvents = events;
  await app.install();
  await app.goto();
  await app.openSession();

  const overview = page.getByRole('navigation', { name: 'Conversation overview' });
  const failed = overview.getByRole('button', { name: /first question/ });
  await expect(failed).toBeVisible();
  await failed.hover();
  const preview = overview.getByRole('tooltip');
  await expect(preview.locator('.overview-preview-prompt')).toContainText('first question');
  await expect(preview.locator('.overview-preview-reply')).toContainText('First answer');
  await expect(preview.locator('.overview-preview-failed')).toBeVisible();
  const transcript = page.locator('#transcript');
  const scrollTopBeforeJump = await transcript.evaluate(node => node.scrollTop);
  await failed.click();
  await expect.poll(() => transcript.evaluate(node => node.scrollTop))
    .toBeLessThan(scrollTopBeforeJump);

  await overview.dispatchEvent('mouseleave');
  await expect(overview.getByRole('tooltip')).toHaveCount(0);
});

test('selected transcript text can be quoted in a floating reply', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  const filler = Array.from({ length: 40 }, (_, index) => `Filler paragraph ${index + 1}.`);
  app.sessionEvents = [
    {
      sequence: 1,
      item: { kind: 'user', payload: { content: 'Show the browser fixture quote reply' } },
    },
    {
      sequence: 2,
      item: {
        kind: 'assistant',
        payload: {
          content: [...filler, 'First answer paragraph.', 'Second answer paragraph.']
            .join('\n\n'),
        },
      },
    },
  ];
  await app.install();
  await app.goto();
  await app.openSession();

  const transcript = page.locator('#transcript');
  const markdown = page.locator('.transcript .msg-content.markdown');
  const first = markdown.getByText('First answer paragraph.');
  const second = markdown.getByText('Second answer paragraph.');
  const bar = page.getByRole('toolbar', { name: 'Selection actions' });
  const reply = page.getByRole('dialog', { name: 'Reply to selection' });
  const comment = reply.getByRole('textbox', { name: 'Reply' });
  const batch = reply.getByRole('checkbox', { name: 'Batch' });
  const task = page.locator('#task');
  const pinned = () => page.evaluate(() => CSS.highlights.has('quote-reply'));
  const selectWord = paragraph => paragraph.dblclick({ position: { x: 8, y: 8 } });
  const openReply = async paragraph => {
    await selectWord(paragraph);
    await bar.getByRole('button', { name: 'Reply' }).click();
    await expect(comment).toBeFocused();
  };
  const scrollTranscript = async delta => {
    const box = await transcript.boundingBox();
    await page.mouse.move(box.x + box.width / 2, box.y + 40);
    await page.mouse.wheel(0, delta);
  };

  // Selecting text offers Reply; Reply opens a composer that
  // keeps the quote in view and painted while the comment is typed.
  await selectWord(first);
  await bar.getByRole('button', { name: 'Reply' }).click();
  await expect(reply.locator('blockquote')).toHaveText('First');
  await expect(comment).toBeFocused();
  expect(await pinned()).toBe(true);
  await expect(reply.getByRole('button', { name: 'Send reply' })).toBeDisabled();

  // Batched, the reply joins the message being written, which is where the
  // reader lands; nothing is sent.
  await batch.check();
  await expect(comment).toBeFocused();
  await expect(reply.getByRole('button', { name: 'Add to message' })).toBeEnabled();
  await page.keyboard.type('Why first?');
  await page.keyboard.press('Enter');
  await expect(reply).toHaveCount(0);
  await expect(task).toHaveValue('> First\n\nWhy first?\n\n');
  await expect(task).toBeFocused();
  expect(await pinned()).toBe(false);
  expect(app.requests.some(request => request.method === 'agent.start')).toBe(false);

  // An offer follows its selection: it goes on Escape, when the selection
  // goes, and when a scroll moves the text from under it.
  await selectWord(first);
  await expect(bar).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(bar).toHaveCount(0);
  await selectWord(first);
  await expect(bar).toBeVisible();
  await page.evaluate(() => document.getSelection().removeAllRanges());
  await expect(bar).toHaveCount(0);
  await selectWord(first);
  await expect(bar).toBeVisible();
  await scrollTranscript(-60);
  await expect(bar).toHaveCount(0);
  await scrollTranscript(60);

  // A reply being typed survives a scroll, and closes on Escape or a press
  // elsewhere.
  await openReply(first);
  await page.keyboard.type('Keep me');
  await scrollTranscript(-60);
  await expect(comment).toHaveValue('Keep me');
  await scrollTranscript(60);
  await page.keyboard.press('Escape');
  await expect(reply).toHaveCount(0);
  await openReply(first);
  await page.locator('main .topbar-title').click();
  await expect(reply).toHaveCount(0);
  await expect(task).toHaveValue('> First\n\nWhy first?\n\n');

  // Text selected outside the transcript gets no offer, and neither does a
  // transcript selection left from earlier when the mouse is pressed and
  // released somewhere else.
  const press = (locator, selected) => locator.evaluate((element, selected) => {
    const event = type => new MouseEvent(type, { bubbles: true, button: 0 });
    element.dispatchEvent(event('mousedown'));
    const range = document.createRange();
    range.selectNodeContents(selected ?? element);
    const selection = document.getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    element.dispatchEvent(event('mouseup'));
  }, selected);
  // Flush selectionchange and the render it schedules before checking absence.
  const settled = () => page.evaluate(() => new Promise(resolve => {
    requestAnimationFrame(() => requestAnimationFrame(resolve));
  }));
  const title = page.locator('main .topbar-title');
  await press(title);
  await settled();
  await expect(bar).toHaveCount(0);
  await press(title, await first.elementHandle());
  await settled();
  await expect(bar).toHaveCount(0);
  await press(first);
  await expect(bar).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(bar).toHaveCount(0);

  // Escape meant for another overlay leaves the reply and its text alone.
  await openReply(first);
  await page.keyboard.type('Still here');
  await page.keyboard.press(await page.evaluate(() =>
    navigator.platform.includes('Mac') ? 'Meta+KeyP' : 'Control+KeyP'));
  const quickOpen = page.getByRole('dialog', { name: 'Search workspace files' });
  await expect(quickOpen).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(quickOpen).toHaveCount(0);
  await expect(comment).toHaveValue('Still here');
  await comment.focus();
  await page.keyboard.press('Escape');
  await expect(reply).toHaveCount(0);

  // A composer holding a shell command is not editing a message: it declines
  // the reply, which says so and keeps what was typed until it is taken.
  const batched = '> First\n\nWhy first?\n\n';
  await task.fill('!echo hello');
  await expect(page.locator('.composer-mode-chip')).toBeVisible();
  await openReply(first);
  await page.keyboard.type('Not a command');
  await page.keyboard.press('Enter');
  await expect(reply.getByRole('status')).toHaveText(/\S/);
  await expect(comment).toHaveValue('Not a command');
  await expect(task).toHaveValue('!echo hello');
  expect(app.requests.some(request => request.method === 'terminal.open')).toBe(false);
  await task.fill(batched);
  await comment.focus();
  await page.keyboard.press('Enter');
  await expect(reply).toHaveCount(0);
  await expect(task).toHaveValue(`${batched}> First\n\nNot a command\n\n`);
  await task.fill(batched);

  // A reply belongs to the conversation it quotes: leaving that conversation
  // from the keyboard takes the reply off screen instead of retargeting it.
  await openReply(second);
  await page.keyboard.type('Wrong place');
  await page.keyboard.press(await page.evaluate(() =>
    navigator.platform.includes('Mac') ? 'Meta+KeyN' : 'Control+KeyN'));
  await expect(page.locator('.empty-title')).toBeVisible();
  await expect(reply).toHaveCount(0);
  await expect(task).toHaveValue('');
  await page.getByText('Rabbita browser fixture', { exact: true }).first().click();
  await expect(second).toBeVisible();
  await expect(reply).toHaveCount(0);
  await expect(task).toHaveValue('> First\n\nWhy first?\n\n');

  // Unbatched, the reply is sent at once with what was already batched.
  await openReply(second);
  await expect(batch).toBeChecked();
  await batch.uncheck();
  await expect(comment).toBeFocused();
  await page.keyboard.type('And this?');
  await page.keyboard.press('Enter');
  await expect(reply).toHaveCount(0);
  await expect.poll(() => app.requests.find(request =>
    request.method === 'agent.start')?.params.task)
    .toBe('> First\n\nWhy first?\n\n> Second\n\nAnd this?');
  await expect(task).toHaveValue('');
});

test('submitting before the next render leaves no text for a new conversation', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  const task = page.locator('#task');
  const prompts = () => app.requests.filter(r => r.method === 'agent.start').map(r => r.params.task);
  await expect(task).toBeEditable();
  await task.focus();
  // Dispatch both events in one turn so a render cannot separate paste and Enter.
  await task.evaluate(input => {
    input.value = 'First prompt';
    input.dispatchEvent(new InputEvent('input', { bubbles: true, inputType: 'insertFromPaste' }));
    input.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true }));
  });
  await expect.poll(prompts).toEqual(['First prompt']);
  await expect(task).toHaveValue('');

  await page.keyboard.press(await page.evaluate(() =>
    navigator.platform.includes('Mac') ? 'Meta+KeyN' : 'Control+KeyN'));
  await expect(page.locator('.empty-title')).toBeVisible();
  await task.pressSequentially('Second prompt');
  await task.press('Enter');
  await expect.poll(prompts).toEqual(['First prompt', 'Second prompt']);
});

test('composer sends a turn and stops the accepted run', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await app.openSession();

  const composer = page.locator('#task');
  await composer.fill('Run the browser E2E turn');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(request =>
    request.method === 'agent.start'))
    .toMatchObject({
      params: {
        task: 'Run the browser E2E turn',
        session: 'session-1',
      },
    });

  await composer.fill('Steer without losing the interrupt control');
  await expect(page.locator('#send')).toBeEnabled();
  await page.locator('#stop').click();
  await expect.poll(() => app.requests.find(request =>
    request.method === 'agent.cancel'))
    .toMatchObject({ params: { run_id: 'run-e2e' } });
});

