import { test, expect } from './support/test.js';
import { CloudHarness, authOrigin, sessionA, sessionB } from './support/cloud_harness.js';
import { openAccountSettings } from './support/settings.js';

function clientTools(app) {
  app.clientMcp = async request => {
    expect(request.action).toBe('dispatch');
    expect(request.account).toBe(app.userId);
    const { message, session } = request;
    const result = value => ({ jsonrpc: '2.0', id: message.id, result: value });
    if (message.method === 'initialize') return result({ serverInfo: { name: 'seekmoon', version: 'test' }, capabilities: { tools: {} }, protocolVersion: '2025-11-25' });
    if (message.method === 'tools/list') return result({ tools: [{ name: 'browser_open' }, { name: 'preview_open' }] });
    if (message.method === 'tools/call' && message.params.name === 'browser_open') {
      await app.page.evaluate(({ session, url, account }) => window.desktopEvent('openseek.browser.event', { kind: 'cloud_open_requested', account, request: 'open-test', session, url }), { session, account: app.userId, url: message.params.arguments.url });
      return result({ content: [{ type: 'text', text: 'opened' }], isError: false });
    }
    return result({});
  };

}

function request(app, session, id, method, params = {}) {
  app.mcpSockets.get(session).send(JSON.stringify({ jsonrpc: '2.0', id, method, params }));
}

async function connected(app, session = sessionA) {
  await expect.poll(() => app.mcpFrames.filter(f => f.session === session && f.frame.type === 'auth').length).toBe(1);
  expect(app.mcpFrames.find(f => f.session === session).frame).toEqual({
    type: 'auth',
    token: `ts_fixture-${app.userId}`,
    client_id: expect.stringMatching(/^\S{1,128}$/),
  });
}

test('client MCP authenticates before discovery, opens a visible Cloud pane, and retains connections across sessions', async ({ page }) => {
  const app = new CloudHarness(page, { desktop: true });
  clientTools(app);
  const nativeRequests = [];
  app.device.onRpc(/^browser\./, request => { nativeRequests.push(request); return {}; });
  await app.install();
  await app.goto();
  await app.open();
  await connected(app);
  request(app, sessionA, 1, 'initialize');
  request(app, sessionA, 2, 'tools/list');
  await expect.poll(() => app.mcpFrames.some(f => f.frame.id === 2)).toBe(true);
  expect(app.mcpFrames.find(f => f.frame.id === 2).frame.result.tools.map(t => t.name)).toEqual(['browser_open', 'preview_open']);
  request(app, sessionA, 3, 'tools/call', { name: 'browser_open', arguments: { url: 'https://example.test/demo' } });
  await expect(page.locator('.browser-address')).toHaveValue('https://example.test/demo');
  await expect.poll(() => nativeRequests.some(r => r.method === 'browser.set_bounds' && r.params.width > 0)).toBe(true);
  await expect.poll(() => nativeRequests.some(r => r.method === 'browser.set_visible' && r.params.visible)).toBe(true);
  await app.open(sessionB);
  await connected(app, sessionB);
  expect(app.mcpSockets.has(sessionA)).toBe(true);
  await expect.poll(() => nativeRequests.filter(r => r.method === 'browser.set_visible').at(-1)?.params.visible).toBe(false);
  await app.open(sessionA);
  await expect.poll(() => nativeRequests.filter(r => r.method === 'browser.set_visible').at(-1)?.params.visible).toBe(true);
  await page.screenshot({ path: 'test-results/cloud-client-mcp-browser.png' });
});

test('desktop sends wait for MCP ready and logout closes every connection', async ({ page }) => {
  const app = new CloudHarness(page, { desktop: true });
  clientTools(app);
  let allow;
  app.pauseMcpReady = new Promise(resolve => { allow = resolve; });
  await app.install();
  await app.goto();
  await app.open();
  await connected(app);
  await page.locator('#task').fill('Please inspect this project');
  await page.locator('#send').click();
  expect(app.requests.filter(r => r.path.endsWith('/commands'))).toHaveLength(0);
  allow();
  await expect.poll(() => app.requests.filter(r => r.path.endsWith('/commands')).length).toBe(1);
  const authClientId = app.mcpFrames.find(f => f.session === sessionA && f.frame.type === 'auth').frame.client_id;
  const promptUrl = new URL(app.requests.find(r => r.path.endsWith('/commands')).url);
  expect(promptUrl.searchParams.get('client_id')).toBe(authClientId);
  await app.open(sessionB);
  await connected(app, sessionB);
  const account = await openAccountSettings(page);
  await account.getByRole('button', { name: 'Sign out', exact: true }).click();
  await expect.poll(() => app.mcpSockets.size).toBe(0);
});



test('session questions survive reopening and answer through Cloud on web', async ({ page }) => {
  const app = new CloudHarness(page);
  const pending = { generation: 1, requests: [{ id: 'question-1', session: sessionA, questions: [{ id: 'branch', title: 'Which branch?' }] }] };
  app.controlSnapshots.set(sessionA, { ...app.controlState(sessionA), data: { ...app.controlState(sessionA).data, status: 'running', active_task_id: 'asking-run', questions: pending } });
  await app.install();
  await app.goto();
  await app.open();
  const card = page.locator('.user-question-card');
  await expect(card).toContainText('Which branch?');
  await app.open(sessionB);
  await expect(card).toHaveCount(0);
  await app.open(sessionA);
  await expect(card).toContainText('Which branch?');
  await card.locator('textarea').fill('release');
  await card.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(card).toHaveCount(0);
  const answers = app.requests.filter(r => r.path.endsWith('/questions/answer'));
  expect(answers.map(r => JSON.parse(r.body))).toEqual([{session: sessionA, id: 'question-1', answers: {branch:'release'}}]);
  expect(app.requests.filter(r => r.path.endsWith('/commands'))).toHaveLength(0);
  expect(app.mcpFrames).toHaveLength(0);
});

test('a failed answer keeps the draft until a closed-question response settles the card', async ({ page }) => {
  const app = new CloudHarness(page);
  const question = { id: 'shared', session: sessionA, questions: [{ id: 'plan', title: 'Which plan?' }] };
  const next = { id: 'next', session: sessionA, questions: [{ id: 'name', title: 'Which name?' }] };
  const pending = { generation: 1, requests: [question, next] };
  const initial = app.controlState(sessionA);
  app.controlSnapshots.set(sessionA, { ...initial, data: { ...initial.data, status: 'running', active_task_id: 'asking', questions: pending } });
  await app.install();
  const replies = [
    { status: 503, body: 'question engine disconnected' },
    { status: 409, body: 'session is archived' },
    { status: 409, json: { generation: 2, requests: [next] } },
  ];
  await page.route('**/questions/answer', route => route.fulfill(replies.shift()));
  await page.goto(`${authOrigin}/cloud/session/${sessionA}`);
  const card = page.locator('.user-question-card');
  const send = card.getByRole('button', { name: 'Send', exact: true });
  await card.locator('textarea').fill('release');
  for (let i = 0; i < 2; i++) {
    await send.click();
    await expect(send).toBeEnabled();
    await expect(card.locator('textarea')).toHaveValue('release');
  }
  await send.click();
  await expect(card).toContainText('Which name?');
  await app.publishControl(sessionA, { questions: pending });
  await expect(card).toContainText('Which name?');
});

test('mobile shell location bridge connects client MCP, binds originating client_id, and answers location_get_current', async ({ page, context }) => {
  await context.addCookies([{ name: 'session', value: 'fixture-account', url: authOrigin }]);
  await page.addInitScript(() => {
    window.__mobileLocationCalls = [];
    window.__mobileLocationReply = {
      status: 'ok',
      latitude: 31.230416,
      longitude: 121.473701,
      coordinate_system: 'WGS84',
      accuracy_meters: 22,
      place: { city: '上海市', district: '黄浦区', formatted_address: '上海市黄浦区人民广场附近' },
    };
    window.__openseekMobileLocation = {
      getCurrent(requestJson) {
        window.__mobileLocationCalls.push(JSON.parse(requestJson));
        return Promise.resolve(JSON.stringify(window.__mobileLocationReply));
      },
    };
  });
  const app = new CloudHarness(page, { desktop: false });
  let allowMcpReady;
  app.pauseMcpReady = new Promise(resolve => { allowMcpReady = resolve; });
  await app.install();
  await page.goto(`${authOrigin}/cloud/session/${sessionA}`);
  await connected(app, sessionA);

  await page.locator('#task').fill('附近有什么好吃的？');
  await page.locator('#send').click();
  expect(app.requests.filter(r => r.path.endsWith('/commands'))).toHaveLength(0);
  allowMcpReady();
  await expect.poll(() => app.requests.filter(r => r.path.endsWith('/commands')).length).toBe(1);

  const authClientId = app.mcpFrames.find(f => f.session === sessionA && f.frame.type === 'auth').frame.client_id;
  const sentCommand = app.requests.find(r => r.path.endsWith('/commands'));
  expect(new URL(sentCommand.url).searchParams.get('client_id')).toBe(authClientId);

  request(app, sessionA, 'list-1', 'tools/list');
  await expect.poll(() => app.mcpFrames.some(f => f.frame.id === 'list-1')).toBe(true);
  expect(app.mcpFrames.find(f => f.frame.id === 'list-1').frame.result.tools.map(t => t.name)).toEqual(['location_get_current']);

  request(app, sessionA, 'call-ok', 'tools/call', {
    name: 'location_get_current',
    arguments: { desired_accuracy: 'precise' },
  });
  await expect.poll(() => app.mcpFrames.some(f => f.frame.id === 'call-ok')).toBe(true);
  const okFrame = app.mcpFrames.find(f => f.frame.id === 'call-ok').frame;
  expect(okFrame.result.isError).toBe(false);
  expect(JSON.parse(okFrame.result.content[0].text)).toMatchObject({
    status: 'ok',
    place: { formatted_address: '上海市黄浦区人民广场附近' },
  });
  expect(await page.evaluate(() => window.__mobileLocationCalls)).toEqual([
    { session: sessionA, desired_accuracy: 'precise' },
  ]);

  await page.evaluate(() => {
    window.__mobileLocationReply = { status: 'denied', can_open_settings: true, message: 'User declined location permission.' };
  });
  request(app, sessionA, 'call-denied', 'tools/call', { name: 'location_get_current', arguments: {} });
  await expect.poll(() => app.mcpFrames.some(f => f.frame.id === 'call-denied')).toBe(true);
  const deniedFrame = app.mcpFrames.find(f => f.frame.id === 'call-denied').frame;
  expect(deniedFrame.result.isError).toBe(true);
  expect(deniedFrame.result.content[0].text).toContain('status=denied');
});
