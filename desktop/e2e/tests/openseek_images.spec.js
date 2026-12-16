import { test, expect } from './support/test.js';
import { readFileSync } from 'node:fs';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const bytes = readFileSync(new URL('../../../deepseek/client/testdata/two-colors.png', import.meta.url));
const png = bytes.toString('base64');
const url = `data:image/png;base64,${png}`;
const image = { name: 'two-colors.png', mimeType: 'image/png', buffer: bytes };

async function open(page) {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await app.openSession();
  await expect(page.getByRole('button', { name: 'Attach files', exact: true })).toBeVisible();
  return app;
}

async function select(page) {
  const chooser = page.waitForEvent('filechooser');
  await page.getByRole('button', { name: 'Attach files', exact: true }).click();
  await (await chooser).setFiles(image);
  await page.getByRole('button', { name: 'Upload to workspace', exact: true }).click();
  await expect(page.locator('.composer .mention-chip').filter({ hasText: 'two-colors.png' })).toBeVisible();
}

async function paste(page) {
  await page.locator('#task').evaluate((target, png) => {
    const transfer = new DataTransfer();
    transfer.items.add(new File([Uint8Array.from(atob(png), c => c.charCodeAt(0))], 'pasted.png', { type: 'image/png' }));
    target.dispatchEvent(new ClipboardEvent('paste', { clipboardData: transfer, bubbles: true, cancelable: true }));
  }, png);
  await page.getByRole('button', { name: 'Upload to workspace', exact: true }).click();
  await expect(page.locator('.composer .mention-chip').filter({ hasText: 'pasted.png' })).toBeVisible();
}

function started(app) {
  const request = app.requests.filter(r => r.method === 'agent.start').at(-1);
  app.notify('agent.started', {
    run_id: 'run-e2e', session: 'session-1', session_root: '/workspace/.openseek',
    submission_id: request.params.submission_id, model: 'deepseek-v4-pro', max_steps: 1000,
  });
}

test('image attachments send as workspace file links while durable image history still renders after reload', async ({ page }) => {
  const app = await open(page);
  await select(page);
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(r => r.method === 'agent.start')?.params.task).toContain(
    '<file path=".openseek/attachments/upload-1/two-colors.png"/>',
  );
  const request = app.requests.find(r => r.method === 'agent.start');
  expect(request.params.images).toEqual([]);
  await expect(page.locator('.composer .mention-chip')).toHaveCount(0);
  const event = { sequence: 18, item: { kind: 'user', payload: {
    content: [{ type: 'text', text: '' }, { type: 'image', media_type: 'image/png', data: png }],
    submission_id: request.params.submission_id,
  } } };
  app.sessionEvents.push(event);
  app.notify('session.event', { session: 'session-1', session_root: '/workspace/.openseek', sequence: 18, event });
  await expect(page.locator('.user-image')).toHaveAttribute('src', url);
  await expect.poll(() => page.locator('.user-image').evaluate(img => img.naturalWidth)).toBeGreaterThan(0);
  await page.reload();
  await app.openSession();
  await expect(page.locator('.user-image')).toHaveAttribute('src', url);
});

test('pasted images attach as workspace file links on non-vision models without warnings', async ({ page }) => {
  const app = await open(page);
  await page.getByRole('button', { name: 'Model', exact: true }).click();
  await page.getByRole('option', { name: 'DeepSeek Pro', exact: true }).click();
  await page.locator('#task').fill('Keep this draft');
  await paste(page);
  await expect(page.locator('.composer').getByRole('alert')).toHaveCount(0);
  await expect(page.locator('#task')).toHaveValue('Keep this draft');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(r => r.method === 'agent.start')?.params.task).toContain(
    '<file path=".openseek/attachments/upload-1/pasted.png"/>',
  );
  expect(app.requests.find(r => r.method === 'agent.start').params.images).toEqual([]);
});

test('OpenSeek restores attached file links after rejection and includes pasted images in steering', async ({ page }) => {
  const app = await open(page);
  app.rpcErrors.set('agent.start', 'Image start rejected');
  await select(page);
  await page.locator('#task').fill('Inspect both colors');
  await page.locator('#send').click();
  await expect(page.getByText('Image start rejected', { exact: false }).first()).toBeVisible();
  await expect(page.locator('.composer .mention-chip').filter({ hasText: 'two-colors.png' })).toHaveCount(1);
  await expect(page.locator('#task')).toHaveValue('Inspect both colors');
  app.rpcErrors.delete('agent.start');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.filter(r => r.method === 'agent.start').length).toBe(2);
  started(app);
  await expect(page.locator('.composer .mention-chip')).toHaveCount(0);
  await paste(page);
  app.rpcErrors.set('agent.steer', 'Steer refused');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(r => r.method === 'agent.steer')?.params.text).toContain(
    '<file path=".openseek/attachments/upload-2/pasted.png"/>',
  );
  expect(app.requests.find(r => r.method === 'agent.steer').params.images).toEqual([]);
  await expect(page.locator('.composer .mention-chip').filter({ hasText: 'pasted.png' })).toHaveCount(1);
});

test('queued OpenSeek image file links survive editing', async ({ page }) => {
  const app = await open(page);
  app.hostSettings.followup_behavior = 'queue';
  await page.reload();
  await app.openSession();
  await page.locator('#task').fill('Begin');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.some(r => r.method === 'agent.start')).toBe(true);
  started(app);
  await select(page);
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(r => r.method === 'agent.queue')?.params.text).toContain(
    '<file path=".openseek/attachments/upload-1/two-colors.png"/>',
  );
  await expect(page.locator('.composer .mention-chip')).toHaveCount(0);
  await page.locator('.queued-input-action[aria-label="Edit"]').click();
  const chip = page.locator('.composer .mention-chip').filter({ hasText: 'two-colors.png' });
  await expect(chip).toBeVisible();
  await page.locator('#task').fill('Compare these');
  let heldRequest;
  const restoreQueue = app.onRpc('agent.queue', (request, next) => {
    if (request.params.action === 'edit') {
      heldRequest = request;
      return new Promise(() => {});
    }
    return next();
  });
  await page.locator('#send').click();
  await expect.poll(() => heldRequest?.params.text).toContain(
    '<file path=".openseek/attachments/upload-1/two-colors.png"/>',
  );
  const remove = chip.locator('.mention-remove');
  await expect(remove).toBeDisabled();
  // Even a click queued before the disabled DOM update cannot change the draft.
  await remove.dispatchEvent('click');
  app.socket.send(JSON.stringify({ jsonrpc: '2.0', id: heldRequest.id, result: { accepted: false } }));
  await expect(remove).toBeEnabled();
  await expect(chip).toBeVisible();
  await expect(page.locator('#task')).toHaveValue('Compare these');
  restoreQueue();
  await page.locator('#send').click();
  await expect(page.locator('#task')).toHaveValue('');
  await expect(page.locator('.composer .mention-chip')).toHaveCount(0);
  await page.locator('.queued-input-action[aria-label="Edit"]').click();
  await expect(chip).toBeVisible();
  await remove.click();
  await expect(page.locator('.composer .mention-chip')).toHaveCount(0);
});

test('durable user, tool, and PTC results render images in order when committed and after reload', async ({ page }) => {
  await page.addInitScript(() => localStorage.setItem('openseek.minimal_transcript', 'false'));
  const app = new DesktopBrowserHarness(page);
  const part = { type: 'image', media_type: 'image/png', data: png };
  const content = [{ type: 'text', text: 'Show the browser fixture before picture' }, part, { type: 'text', text: 'After picture' }];
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: '', tool_calls: [
      { id: 'mixed', name: 'image', arguments: '{}' },
      { id: 'picture', name: 'image', arguments: '{}' },
      { id: 'direct-image', name: 'image', arguments: '{"path":"picture.png"}' },
      { id: 'ptc-image', name: 'mbtx', arguments: '{"source":"image inspection"}' },
    ] } } },
    { sequence: 3, item: { kind: 'tool_result', payload: {
      tool_call_id: 'mixed', tool_name: 'image', content, is_error: false,
    } } },
    { sequence: 4, item: { kind: 'tool_result', payload: {
      tool_call_id: 'picture', tool_name: 'image', content: [part], is_error: false,
    } } },
  ];
  await app.install();
  await app.goto();
  await app.openSession();
  const user = page.locator('.user-bubble');
  await expect(user.locator('.user-image')).toHaveAttribute('src', url);
  expect(await user.locator('.msg-content, .user-images').evaluateAll(nodes =>
    nodes.map(node => node.querySelector('img') ? 'image' : node.textContent),
  )).toEqual(['Show the browser fixture before picture', 'image', 'After picture']);

  for (const [index, [id, name]] of [['direct-image', 'image'], ['ptc-image', 'mbtx']].entries()) {
    const event = { sequence: index + 5, item: { kind: 'tool_result', payload: {
      tool_call_id: id, tool_name: name, is_error: false,
      brief: name === 'image' ? 'image picture.png' : 'image inspection',
      content: [
        { type: 'text', text: 'Image: /workspace/picture.png' },
        { type: 'image', media_type: 'image/png', data: png },
      ],
      ...(name === 'mbtx' ? { data: { ptc_calls: [{
        name: 'image', arguments: { path: 'picture.png' }, status: 'done',
        result: { version: 1, content: 'Image: /workspace/picture.png', is_error: false },
      }] } } : {}),
    } } };
    app.sessionEvents.push(event);
    app.notify('session.event', { session: 'session-1', session_root: '/workspace/.openseek', sequence: event.sequence, event });
  }

  async function verify() {
    const results = page.locator('#transcript details.tool-result').filter({ has: page.locator('.user-image') });
    await expect(results).toHaveCount(4);
    for (const result of await results.all()) {
      if (!(await result.evaluate(node => node.open))) await result.locator(':scope > summary').click();
      await expect(result.locator('.user-image')).toHaveAttribute('src', url);
      await expect.poll(() => result.locator('.user-image').evaluate(img => img.naturalWidth)).toBeGreaterThan(0);
    }
    const sections = await results.first().locator(':scope > .tool-call-section, :scope > .user-images').evaluateAll(nodes =>
      nodes.map(node => node.querySelector('img') ? 'image' : node.textContent),
    );
    expect(sections).toEqual([expect.stringContaining('Show the browser fixture before picture'), 'image', expect.stringContaining('After picture')]);
  }
  await verify();
  await page.reload();
  await app.openSession();
  await verify();
});
