import { test, expect, terminalText } from './support/test.js';
import { CloudHarness, sessionA } from './support/cloud_harness.js';
import { CloudTerminalHarness } from './support/cloud_terminal_harness.js';

const show = page => page.locator('main .terminal-toggle');
const screen = page => page.locator('.terminal-instance:visible');
const input = page => page.locator('.terminal-instance:visible .xterm-helper-textarea');

async function setup(page) {
  const cloud = new CloudHarness(page, { allowShell: true });
  const terminal = new CloudTerminalHarness(page);
  await cloud.install();
  await terminal.install();
  await cloud.goto();
  return { cloud, terminal };
}

test('Cloud terminal authenticates before RPC and reuses xterm input, resize and output acknowledgements', async ({ page }) => {
  const { cloud, terminal } = await setup(page);
  terminal.authenticate = false;
  await cloud.open();
  await show(page).click();
  await expect.poll(() => terminal.connections.length).toBe(1);
  const connection = terminal.connections[0];
  await expect.poll(() => connection.frames.length).toBe(1);
  expect(connection.frames).toEqual([{ type: 'auth', token: 'ts_fixture-123' }]);
  expect(new URL(connection.url).search).toBe('');
  connection.socket.send(JSON.stringify({ type: 'authenticated' }));
  await expect.poll(() => terminal.requests('terminal.open').length).toBe(1);
  expect(terminal.requests('terminal.open')[0].params).toMatchObject({ session: sessionA });
  await input(page).focus();
  await page.keyboard.insertText('echo hello');
  await expect.poll(() => terminal.requests('terminal.input').length).toBe(1);
  expect(terminal.requests('terminal.input')[0].params).toEqual({ id: 'terminal-1', data: 'echo hello' });
  await page.keyboard.press('Enter');
  await expect.poll(() => terminal.requests('terminal.input').length).toBe(2);
  expect(terminal.requests('terminal.input')[1].params.data).toBe('\r');
  terminal.output(connection, 'hello from Cloud\r\n');
  await expect.poll(() => terminalText(screen(page))).toContain('hello from Cloud');
  await expect.poll(() => terminal.requests('terminal.ack').length).toBe(1);
  expect(terminal.requests('terminal.ack')[0].params).toEqual({ id: 'terminal-1', sequence: 1 });
  await page.setViewportSize({ width: 1100, height: 800 });
  await expect.poll(() => terminal.requests('terminal.resize').length).toBeGreaterThan(0);
  await page.locator('.terminal-tab .tab-close').click();
  await expect.poll(() => terminal.requests('terminal.close').length).toBe(1);
  expect(cloud.hostRequests.filter(request => request.method.startsWith('terminal.'))).toEqual([]);
});
