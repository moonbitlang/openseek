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
  await expect(page.locator('.composer-image img')).toHaveAttribute('src', url);
}

async function paste(page) {
  await page.locator('#task').evaluate((target, png) => {
    const transfer = new DataTransfer();
    transfer.items.add(new File([Uint8Array.from(atob(png), c => c.charCodeAt(0))], 'pasted.png', { type: 'image/png' }));
    target.dispatchEvent(new ClipboardEvent('paste', { clipboardData: transfer, bubbles: true, cancelable: true }));
  }, png);
  await expect(page.locator('.composer-image img')).toHaveAttribute('src', url);
}

function started(app) {
  const request = app.requests.filter(r => r.method === 'agent.start').at(-1);
  app.notify('agent.started', {
    run_id: 'run-e2e', session: 'session-1', session_root: '/workspace/.openseek',
    submission_id: request.params.submission_id, model: 'deepseek-v4-pro', max_steps: 1000,
  });
}

test('image-only OpenSeek input is sent and renders from durable history after reload', async ({ page }) => {
  const app = await open(page);
  await select(page);
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(r => r.method === 'agent.start')?.params.images).toEqual([url]);
  const request = app.requests.find(r => r.method === 'agent.start');
  expect(request.params.task).toBe('');
  await expect(page.locator('.composer-image')).toHaveCount(0);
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

test('OpenSeek restores images after rejection and includes pasted images in steering', async ({ page }) => {
  const app = await open(page);
  app.rpcErrors.set('agent.start', 'Image start rejected');
  await select(page);
  await page.locator('#task').fill('Inspect both colors');
  await page.locator('#send').click();
  await expect(page.getByText('Image start rejected', { exact: false }).first()).toBeVisible();
  await expect(page.locator('.composer-image')).toHaveCount(1);
  await expect(page.locator('#task')).toHaveValue('Inspect both colors');
  app.rpcErrors.delete('agent.start');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.filter(r => r.method === 'agent.start').length).toBe(2);
  started(app);
  await expect(page.locator('.composer-image')).toHaveCount(0);
  await paste(page);
  app.rpcErrors.set('agent.steer', 'Steer refused');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(r => r.method === 'agent.steer')?.params.images).toEqual([url]);
  await expect(page.locator('.composer-image')).toHaveCount(1);
});

test('queued OpenSeek images survive editing', async ({ page }) => {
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
  await expect.poll(() => app.requests.find(r => r.method === 'agent.queue')?.params.images).toEqual([url]);
  await expect(page.locator('.composer-image')).toHaveCount(0);
  await page.locator('.queued-input-action[aria-label="Edit"]').click();
  await expect(page.locator('.composer-image img')).toHaveAttribute('src', url);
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
  await expect.poll(() => heldRequest?.params.images).toEqual([url]);
  const remove = page.locator('.composer-image-remove');
  await expect(remove).toBeDisabled();
  // Even a click queued before the disabled DOM update cannot change the draft.
  await remove.dispatchEvent('click');
  app.socket.send(JSON.stringify({ jsonrpc: '2.0', id: heldRequest.id, result: { accepted: false } }));
  await expect(remove).toBeEnabled();
  await expect(page.locator('.composer-image img')).toHaveAttribute('src', url);
  await expect(page.locator('#task')).toHaveValue('Compare these');
  restoreQueue();
  await page.locator('#send').click();
  await expect(page.locator('#task')).toHaveValue('');
  await expect(page.locator('.composer-image')).toHaveCount(0);
  await page.locator('.queued-input-action[aria-label="Edit"]').click();
  await expect(page.locator('.composer-image img')).toHaveAttribute('src', url);
  await remove.click();
  await expect(page.locator('.composer-image')).toHaveCount(0);
});

test('durable user and tool content render images between their text parts', async ({ page }) => {
  await page.addInitScript(() => localStorage.setItem('openseek.minimal_transcript', 'false'));
  const app = new DesktopBrowserHarness(page);
  const part = { type: 'image', media_type: 'image/png', data: png };
  const content = [{ type: 'text', text: 'Show the browser fixture before picture' }, part, { type: 'text', text: 'After picture' }];
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: '', tool_calls: [
      { id: 'mixed', name: 'image', arguments: '{}' },
      { id: 'picture', name: 'image', arguments: '{}' },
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
  const results = page.locator('#transcript details.tool-result');
  await expect(results).toHaveCount(2);
  for (const result of await results.all()) {
    await result.locator('.tool-result-summary').click();
    await expect(result.locator('.user-image')).toBeVisible();
    await expect.poll(() => result.locator('.user-image').evaluate(img => img.naturalWidth)).toBeGreaterThan(0);
  }
  const sections = await results.first().locator(':scope > .tool-call-section, :scope > .user-images').evaluateAll(nodes =>
    nodes.map(node => node.querySelector('img') ? 'image' : node.textContent),
  );
  expect(sections).toEqual([expect.stringContaining('Show the browser fixture before picture'), 'image', expect.stringContaining('After picture')]);
});

test('image and PTC results display images when committed and after reload', async ({ page }) => {
  await page.addInitScript(() => localStorage.setItem('openseek.minimal_transcript', 'false'));
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = [{ sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture' } } }, { sequence: 2, item: { kind: 'assistant', payload: {
    content: '', tool_calls: [
      { id: 'direct-image', name: 'image', arguments: '{"path":"picture.png"}' },
      { id: 'ptc-image', name: 'mbtx', arguments: '{"source":"image inspection"}' },
    ],
  } } }];
  await app.install();
  await app.goto();
  await app.openSession();
  for (const [index, [id, name]] of [['direct-image', 'image'], ['ptc-image', 'mbtx']].entries()) {
    const event = { sequence: index + 3, item: { kind: 'tool_result', payload: {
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
    await expect(results).toHaveCount(2);
    for (const result of await results.all()) {
      if (!(await result.evaluate(node => node.open))) await result.locator(':scope > summary').click();
      await expect(result.locator('.user-image')).toHaveAttribute('src', url);
      await expect.poll(() => result.locator('.user-image').evaluate(img => img.naturalWidth)).toBeGreaterThan(0);
    }
  }
  await verify();
  await page.reload();
  await app.openSession();
  await verify();
});

test('deferred tool_result images load on demand only when revealed', async ({ page }) => {
  await page.addInitScript(() => localStorage.setItem('openseek.minimal_transcript', 'false'));
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture' } } },
    { sequence: 2, item: { kind: 'assistant', payload: {
      content: '',
      tool_calls: [{ id: 'img-1', name: 'read_image', arguments: '{"path":"preview.png"}' }],
    } } },
    { sequence: 3, item: { kind: 'tool_result', payload: {
      tool_call_id: 'img-1',
      tool_name: 'read_image',
      is_error: false,
      brief: 'read_image preview.png',
      content: [
        { type: 'text', text: 'Image: preview.png' },
        { type: 'image', media_type: 'image/png', data: png },
      ],
    } } },
  ];
  app.onRpc('session.load', (request, next) => {
    const reply = next();
    if (request.params?.defer_images !== true) {
      return reply;
    }
    reply.session = {
      ...reply.session,
      events: reply.session.events.map(event => event.sequence !== 3 ? event : {
        ...event,
        item: {
          ...event.item,
          payload: {
            ...event.item.payload,
            content: [
              { type: 'text', text: 'Image: preview.png' },
              { type: 'image_ref', media_type: 'image/png', byte_length: 70 },
            ],
          },
        },
      }),
    };
    return reply;
  });
  await app.install();
  await app.goto();
  await app.openSession();
  expect(app.requests.some(r => r.method === 'session.load' && r.params?.defer_images === true)).toBe(true);
  const result = page.locator('#transcript details.tool-result');
  await expect(result).toHaveCount(1);
  // While the disclosure is collapsed, no session.read_image request fires.
  await page.waitForTimeout(150);
  expect(app.requests.filter(r => r.method === 'session.read_image')).toHaveLength(0);
  // Opening the disclosure triggers exactly one session.read_image request.
  await result.locator('.tool-result-summary').click();
  await expect(result.locator('.user-image')).toHaveAttribute('src', url);
  await expect.poll(() => result.locator('.user-image').evaluate(img => img.naturalWidth)).toBeGreaterThan(0);
  const imageRequests = app.requests.filter(r => r.method === 'session.read_image');
  expect(imageRequests).toHaveLength(1);
  expect(imageRequests[0].params).toMatchObject({
    session: 'session-1',
    sequence: 3,
    part_index: 1,
  });
  // Closing and reopening uses the loaded node without another RPC.
  await result.locator('.tool-result-summary').click();
  await result.locator('.tool-result-summary').click();
  await page.waitForTimeout(100);
  expect(app.requests.filter(r => r.method === 'session.read_image')).toHaveLength(1);
});
