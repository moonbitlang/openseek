import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function openTerminal(page, app) {
  await app.install();
  await app.goto();
  await app.openSession();
  await page.getByTitle('Show terminal (Ctrl+`)').click();
  await expect.poll(() => app.requests.filter(r => r.method === 'terminal.open').length).toBe(1);
  const input = page.locator('.terminal-instance:visible .xterm-helper-textarea');
  await input.focus();
  return input;
}

test('socket loss reconnects without replaying input, and host write rejection pauses input without reconnecting', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  let held = false;
  app.onRpc('terminal.input', (_request, next) => {
    if (!held) {
      held = true;
      // The host received the input but its acknowledgement never arrives.
      return new Promise(() => {});
    }
    return next();
  });
  await openTerminal(page, app);
  await page.keyboard.insertText('maybe-delivered');
  await expect.poll(() => app.requests.filter(r => r.method === 'terminal.input').length).toBe(1);
  await page.keyboard.insertText('queued-tail');
  const oldSocket = app.socket;
  // Hold the new shell open request so its pending status cannot race the reply.
  const reopen = Promise.withResolvers();
  app.onRpc('terminal.open', async (_request, next) => {
    await reopen.promise;
    return next();
  });
  await oldSocket.close({ code: 1011, reason: 'test network interruption' });
  const status = page.locator('.terminal-status');
  await expect.poll(() => app.requests.filter(r => r.method === 'terminal.open').length).toBe(2);
  await expect(status).toBeVisible();
  const reconnecting = await status.innerText();
  reopen.resolve();
  await expect(status).not.toHaveText(reconnecting);
  await expect(status).toBeVisible();
  expect(app.socket).not.toBe(oldSocket);
  expect(app.requests.filter(r => r.method === 'terminal.input').map(r => r.params)).toEqual([
    { id: 'terminal-1', data: 'maybe-delivered' },
  ]);
  await page.locator('.terminal-instance:visible .xterm-helper-textarea').focus();
  await page.keyboard.insertText('fresh-input');
  await expect.poll(() => app.requests.filter(r => r.method === 'terminal.input').map(r => r.params)).toEqual([
    { id: 'terminal-1', data: 'maybe-delivered' },
    { id: 'terminal-2', data: 'fresh-input' },
  ]);
  await expect(status).toHaveCount(0);

  // Error text must not be used to classify a transport failure.
  app.rpcErrors.set('terminal.input', 'connection lost while writing PTY');
  const socket = app.socket;
  await page.keyboard.insertText('rejected');
  await expect(page.locator('.terminal-error')).toBeVisible();
  await page.keyboard.insertText('must-not-send');
  app.notify('terminal.output', { id: 'terminal-2', sequence: 1, data: Buffer.from('OUTPUT_STILL_WORKS\r\n').toString('base64') });
  await expect(page.locator('.terminal-instance:visible .xterm-rows')).toContainText('OUTPUT_STILL_WORKS');
  expect(app.requests.filter(r => r.method === 'terminal.input')).toHaveLength(3);
  expect(app.requests.filter(r => r.method === 'terminal.open')).toHaveLength(2);
  expect(app.socket).toBe(socket);
});
