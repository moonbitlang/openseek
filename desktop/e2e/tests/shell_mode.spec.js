import { test, expect, terminalText } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function open(page) {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await app.openSession();
  return app;
}

// The `<user_shell_command>` envelope a `!` command's result travels in; the
// engine stores it as the durable user message.
function envelope(command, result) {
  return `<user_shell_command>\n<command>\n${command}\n</command>\n<result>\n${result}\n</result>\n</user_shell_command>`;
}

async function typeCommand(page, text) {
  const task = page.locator('#task');
  await task.pressSequentially(text);
  await expect(page.locator('.composer-mode-chip')).toBeVisible();
  // A script, unlike a person, can type and press Enter inside one animation
  // frame, which Rabbita would render once against an unchanged value.
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  await task.press('Enter');
}

// The terminal session the page opened for `command`: the harness names
// sessions `terminal-N` in open order.
async function commandTerminal(app, command) {
  await expect.poll(() => app.requests.some(r => r.method === 'terminal.open' && r.params.command === command)).toBe(true);
  const opens = app.requests.filter(r => r.method === 'terminal.open');
  return `terminal-${opens.findIndex(r => r.params.command === command) + 1}`;
}

// What the host pushes while a command runs and when it ends.
function print(app, id, text, sequence = 1) {
  app.notify('terminal.output', { id, sequence, data: Buffer.from(text).toString('base64') });
}

function exit(app, id, code) {
  app.notify('terminal.exit', { id, code });
}

// A finished command's result is sent like a typed message: as the prompt of
// a new turn while the conversation is idle.
function sentResult(app) {
  return app.requests.filter(r => r.method === 'agent.start').at(-1)?.params.task;
}

// The running row's button: the terminal stays out of the way until asked for.
async function showTerminal(page) {
  await page.locator('.shell-commands-running').getByRole('button').click();
  await expect(page.locator('.terminal-panel')).toBeVisible();
}

test('a ! command runs in a terminal tab and its output becomes a card', async ({ page }) => {
  const app = await open(page);
  const task = page.locator('#task');
  await typeCommand(page, '!ls -la');
  // The command is a terminal session's only process, at a real terminal's
  // size, but the panel does not open for it: the composer keeps the focus
  // and lists the command as running.
  const id = await commandTerminal(app, 'ls -la');
  await expect(page.locator('.terminal-panel')).toBeHidden();
  await expect(page.locator('.shell-commands-running')).toContainText('ls -la');
  await expect(task).toHaveValue('');
  await expect(task).toBeFocused();
  expect(app.requests.some(r => r.method === 'agent.start')).toBe(false);
  // Colored output: the terminal shows the colors, the conversation gets the
  // text the terminal rendered.
  print(app, id, 'total 0\r\n\x1b[31mls: cannot access x\x1b[0m\r\n');
  exit(app, id, 2);
  // The result starts a turn, so the agent answers it.
  await expect.poll(() => app.requests.find(r => r.method === 'agent.start')?.params)
    .toMatchObject({ session: 'session-1', task: envelope('ls -la', 'exit=2\ntotal 0\nls: cannot access x') });
  await expect(page.locator('.shell-commands-running')).toHaveCount(0);
  // Its tab retired with it, and the panel never opened.
  await expect(page.locator('.terminal-tab')).toHaveCount(0);
  await expect(page.locator('.terminal-panel')).toBeHidden();
  // The output arrives as the durable user message the engine appended.
  const start = app.requests.find(r => r.method === 'agent.start').params;
  const text = sentResult(app);
  const event = {
    sequence: 18,
    item: {
      kind: 'user',
      payload: {
        content: [{ type: 'text', text }],
        submission_id: start.submission_id,
      },
    },
  };
  app.sessionEvents.push(event);
  app.notify('session.event', { session: 'session-1', session_root: '/workspace/.openseek', sequence: 18, event });
  const card = page.locator('.user-bubble .user-shell-command');
  await expect(card.locator('.user-shell-line')).toContainText('ls -la');
  await expect(card.locator('.user-shell-status')).toContainText('2');
  await expect(card.locator('.user-shell-output')).toHaveText('total 0\nls: cannot access x');
  await expect(page.locator('.user-bubble', { hasText: '<user_shell_command>' })).toHaveCount(0);
  // The command that ran comes back from history as the draft that ran it.
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  await task.press('ArrowUp');
  await expect(task).toHaveValue('!ls -la');
});

test('the running row opens the terminal, where Ctrl+C interrupts the command', async ({ page }) => {
  const app = await open(page);
  await typeCommand(page, '!sleep 100000');
  const id = await commandTerminal(app, 'sleep 100000');
  print(app, id, 'waiting...\r\n');
  await showTerminal(page);
  // What it printed while nobody was looking is on its screen.
  await expect(page.locator('.terminal-tab')).toContainText('sleep 100000');
  await expect.poll(() => terminalText(page.locator('.terminal-instance').last())).toContain('waiting...');
  await page.locator('.terminal-instance .xterm').last().click();
  await page.keyboard.press('Control+C');
  await expect.poll(() => app.requests.find(r => r.method === 'terminal.input')?.params)
    .toMatchObject({ id, data: '\x03' });
  // The host reports a signal death as a negative status: the command did
  // not choose an exit code, so the result reads as cancelled.
  print(app, id, '^C\r\n', 2);
  exit(app, id, -2);
  await expect.poll(() => sentResult(app))
    .toBe(envelope('sleep 100000', 'exit=cancelled\nwaiting...\n^C'));
  await expect(page.locator('.shell-commands-running')).toHaveCount(0);
});

test('a command finishing beside an open shell tab leaves the keyboard in the composer', async ({ page }) => {
  const app = await open(page);
  // The user's own shell is open in the panel.
  await page.locator('button.terminal-toggle').click();
  await expect(page.locator('.terminal-tab')).toBeVisible();
  await page.locator('#task').click();
  await typeCommand(page, '!ls');
  const id = await commandTerminal(app, 'ls');
  await expect(page.locator('.terminal-tab')).toHaveCount(2);
  print(app, id, 'src\r\n');
  exit(app, id, 0);
  // The command tab retires and the shell tab is back on screen, but the
  // next keystrokes still belong to the draft.
  await expect(page.locator('.terminal-tab')).toHaveCount(1);
  await expect(page.locator('.terminal-panel')).toBeVisible();
  await expect(page.locator('#task')).toBeFocused();
});

test('a wide character at the wrap column gains no space in the result', async ({ page }) => {
  const app = await open(page);
  await typeCommand(page, '!ls');
  const id = await commandTerminal(app, 'ls');
  // 79 columns of ASCII, then a double-width character that cannot fit in the
  // 80th: the terminal wraps it whole and leaves that cell empty.
  const line = 'a'.repeat(79) + '文件.txt';
  // A space the command did print stays.
  print(app, id, line + '\r\nprinted trailing space \r\n');
  exit(app, id, 0);
  await expect.poll(() => sentResult(app)).toBe(envelope('ls', 'exit=0\n' + line + '\nprinted trailing space '));
});

test('output that outruns the terminal scrollback is marked truncated', async ({ page }) => {
  const app = await open(page);
  await typeCommand(page, '!yes');
  const id = await commandTerminal(app, 'yes');
  // More lines than the emulator keeps: the first ones are gone for good,
  // even though what is left is short.
  print(app, id, 'first line\r\n' + '\r\n'.repeat(10100) + 'last line\r\n');
  exit(app, id, 0);
  await expect.poll(() => sentResult(app), { timeout: 15000 }).toBeTruthy();
  const result = sentResult(app);
  expect(result).toContain('truncated=true');
  expect(result).toContain('last line');
  expect(result).not.toContain('first line');
});
