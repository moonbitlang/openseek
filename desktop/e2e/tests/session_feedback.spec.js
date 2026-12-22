import { test, expect } from './support/test.js';
import { CloudHarness, authOrigin, cloudOrigin, sessionA } from './support/cloud_harness.js';

const message = '  窗口闪烁\n<em>second line</em>  ';
const url = `${authOrigin}/v1/feedback/fb_test`;

test('Cloud feedback reports progress inline, retains edits and retries in the composer', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  const app = new CloudHarness(page, { desktop: false });
  app.historyTurns.set(sessionA, Array.from({ length: 80 }, (_, i) => {
    const sequence = i * 2 + 1;
    return {
      messages: [{ task_id: `turn-${i}`, kind: 'user', data: {}, id: sequence, engine_sequence: sequence, created_at: sequence }],
      events: [
        { sequence, item: { kind: 'user', payload: { content: `Persisted question (${i + 1})` } } },
        { sequence: sequence + 1, item: { kind: 'terminal', payload: { kind: 'finished' } } },
      ],
    };
  }));
  await app.install();
  const posts = [];
  const gates = Array.from({ length: 3 }, () => {
    let finish;
    const pending = new Promise(resolve => { finish = resolve; });
    return { pending, finish };
  });
  await page.route(`${cloudOrigin}/v1/sessions/${sessionA}/feedback`, async route => {
    expect(route.request().headers().authorization).toBe('Bearer ts_fixture-123');
    expect(route.request().headers()['content-type']).toContain('application/json');
    posts.push(route.request().postDataJSON());
    const attempt = posts.length;
    await gates[attempt - 1].pending;
    return route.fulfill(attempt !== 1 ? { status: 201, json: { id: 'fb_test' } } : { status: 502, json: { error: 'storage unavailable' } });
  });
  await page.goto(`${authOrigin}/cloud/session/${sessionA}`);
  await expect(page.locator('#transcript .msg.user .msg-content')).toHaveText(['Persisted question (80)']);
  const task = page.locator('#task');
  await task.fill('/feed');
  const completion = page.locator('.completion-item').filter({ hasText: '/feedback' });
  await expect(completion.locator('.completion-detail', { hasText: /\S/ })).toBeVisible();
  await completion.click();
  const commandPrefix = '/feedback ';
  await expect(task).toHaveValue(commandPrefix);
  await expect(page.locator('#send')).toBeDisabled();
  await task.press('Enter');
  await expect(task).toHaveValue(commandPrefix);
  const dialog = page.getByRole('dialog', { name: 'Export conversation' });
  const status = page.locator('.composer-feedback-status');
  const command = commandPrefix + message;
  const retry = message + ' edited';
  await page.evaluate(() => navigator.clipboard.writeText('original clipboard'));
  await task.fill(command);
  await task.press('Enter');
  await expect(status).toHaveAttribute('role', 'status');
  await expect(status.locator('.composer-feedback-message')).toHaveJSProperty('textContent', message);
  await expect(task).toHaveValue('');
  await expect(task).toBeFocused();
  await expect(dialog).toBeHidden();
  await expect.poll(() => posts.length).toBe(1);
  gates[0].finish();
  await expect(status).toContainText('storage unavailable');
  await expect(task).toHaveValue(command);
  await task.fill(commandPrefix + retry);
  await task.press('Enter');
  await expect(status.locator('.composer-feedback-message')).toHaveJSProperty('textContent', retry);
  await expect(task).toHaveValue('');
  await expect.poll(() => posts.length).toBe(2);
  gates[1].finish();
  await expectSubmitted(status);
  await expect(task).toHaveValue('');
  await expect(dialog).toBeHidden();
  await expect(page.getByText(url, { exact: true })).toHaveCount(0);
  expect(await page.evaluate(() => navigator.clipboard.readText())).toBe('original clipboard');

  // Deliver input and Enter before the composer can render the typed draft,
  // and send the next chat message while feedback is still pending.
  await task.evaluate((field, cmd) => {
    field.focus();
    field.value = cmd;
    field.dispatchEvent(new InputEvent('input', { bubbles: true, data: cmd, inputType: 'insertText' }));
    field.dispatchEvent(new KeyboardEvent('keydown', {
      bubbles: true, cancelable: true, key: 'Enter', code: 'Enter', keyCode: 13,
    }));
  }, command);
  await expect(status.locator('.composer-feedback-message')).toHaveJSProperty('textContent', message);
  await expect(task).toHaveValue('');
  await task.fill('next chat message');
  await task.press('Enter');
  await expect.poll(() => app.requests.some(r =>
    r.path.endsWith('/commands') && JSON.parse(r.body).command?.content === 'next chat message'
  )).toBe(true);
  await expect(status.locator('.composer-feedback-message')).toHaveJSProperty('textContent', message);
  await task.fill('unsent draft while feedback is pending');
  gates[2].finish();
  await expectSubmitted(status);
  await expect(task).toHaveValue('unsent draft while feedback is pending');
  expect(posts).toHaveLength(3);
  for (const [index, body] of posts.entries()) {
    expect(body).toEqual({ message: index === 1 ? retry : message, environment: {
      client: 'browser', app_version: process.env.SEEKMOON_BROWSER_RELEASE || 'unknown',
      platform: expect.any(String), locale: expect.any(String), user_agent: expect.any(String),
    } });
  }
});

// A success retires the pending payload and leaves a non-error acknowledgement.
async function expectSubmitted(status) {
  await expect(status.locator('.composer-feedback-message')).toHaveCount(0);
  await expect(status).toHaveAttribute('role', 'status');
  await expect(status).toHaveText(/\S/);
}

test('browser sign-in restores newer typing and the separate feedback retry', async ({ page }) => {
  const app = new CloudHarness(page, { cached: false });
  app.accountSignedIn = true;
  await app.install();
  let uploads = 0;
  let release;
  const pending = new Promise(resolve => { release = resolve; });
  await page.route(`${cloudOrigin}/v1/sessions/${sessionA}/feedback`, async route => {
    uploads++;
    if (uploads === 1) await pending;
    expect(route.request().postDataJSON().message).toBe(message);
    return route.fulfill(uploads === 1
      ? { status: 401, json: { error: 'unauthorized' } }
      : { status: 201, json: { id: 'fb_test', url } });
  });
  await page.goto(`${authOrigin}/cloud/session/${sessionA}`);
  const task = page.locator('#task');
  const command = '/feedback ' + message;
  const status = page.locator('.composer-feedback-status');
  await task.fill(command);
  await task.press('Enter');
  await expect(status.locator('.composer-feedback-message')).toHaveJSProperty('textContent', message);
  await task.fill('draft for my next message');
  release();
  const navigation = page.waitForRequest(request => new URL(request.url()).pathname === '/v2/auth/login');
  await status.getByRole('button', { name: 'Sign in' }).click();
  expect(new URL((await navigation).url()).searchParams.get('return_to')).toBe('/cloud/session/' + sessionA);
  await expect(status.getByRole('button', { name: 'Retry' })).toBeVisible();
  await expect(task).toHaveValue('draft for my next message');
  expect(uploads).toBe(1);
  await status.getByRole('button', { name: 'Retry' }).click();
  await expectSubmitted(status);
  await expect(task).toHaveValue('draft for my next message');
  expect(uploads).toBe(2);
});
