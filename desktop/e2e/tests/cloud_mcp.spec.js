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

test('Desktop Cloud Browse keeps native views with their conversation and hides covered pages', async ({ page }, testInfo) => {
  const app = new CloudHarness(page, { desktop: true });
  const native = [];
  app.device.onRpc(/^browser\./, request => { native.push(request); return {}; });
  await app.install(); await app.goto(); await app.open();
  await page.getByRole('button', { name: 'Show panel', exact: true }).click();
  await page.locator('.dock-launcher').getByRole('button', { name: /^Browse / }).click();
  const address = page.locator('.browser-address');
  await address.fill('https://example.test/manual'); await address.press('Enter');
  await expect.poll(() => native.find(r => r.method === 'browser.open')?.params.url).toBe('https://example.test/manual');
  const id = native.find(r => r.method === 'browser.open').params.id;
  const visible = () => native.filter(r => r.method === 'browser.set_visible' && r.params.id === id).at(-1)?.params.visible;
  await expect.poll(() => native.some(r => r.method === 'browser.set_bounds' && r.params.id === id && r.params.width > 0 && r.params.height > 0)).toBe(true);
  await expect.poll(visible).toBe(true);
  await page.getByRole('button', { name: 'New tab', exact: true }).click();
  await expect.poll(visible).toBe(false);
  await page.keyboard.press('Escape'); await expect.poll(visible).toBe(true);
  await app.open(sessionB); await expect.poll(visible).toBe(false);
  await app.open(sessionA);
  await expect(address).toHaveValue('https://example.test/manual');
  await expect.poll(visible).toBe(true);
  await page.screenshot({ path: testInfo.outputPath('cloud-manual-browser.png') });
  await page.locator('.editor-tab.active .tab-close').click();
  await expect.poll(() => native.some(r => r.method === 'browser.close' && r.params.id === id)).toBe(true);
  expect(app.requests.some(r => r.method === 'POST' && r.path.endsWith('/previews'))).toBe(false);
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



for (const desktop of [false, true]) {
  test(`session questions survive reopening and answer through Cloud on ${desktop ? 'desktop' : 'web'}`, async ({ page }) => {
    const app = new CloudHarness(page, { desktop });
    if (desktop) clientTools(app);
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
    if (!desktop) expect(app.mcpFrames).toHaveLength(0);
  });
}

test('answering on one device closes the card on another connected page', async ({ page, context }) => {
  const otherPage = await context.newPage();
  try {
    const pages = [page, otherPage];
    const devices = pages.map(p => new CloudHarness(p));
    const question = { id: 'shared-id', session: sessionA, questions: [{ id: 'plan', title: 'Use this plan?', options: ['Yes'] }] };
    for (const device of devices) {
      await device.install();
      const initial = device.controlState(sessionA);
      device.controlSnapshots.set(sessionA, { ...initial, data: { ...initial.data, status: 'running', active_task_id: 'asking-run', questions: { generation: 1, requests: [question] } } });
      await device.page.goto(`${authOrigin}/cloud/session/${sessionA}`);
      await expect(device.page.locator('.user-question-card')).toContainText('Use this plan?');
    }
    const card = page.locator('.user-question-card');
    await card.getByRole('button', { name: 'Yes', exact: true }).click();
    await card.getByRole('button', { name: 'Send', exact: true }).click();
    await expect(card).toHaveCount(0);
    await devices[1].publishControl(sessionA, { questions: devices[0].controlState(sessionA).data.questions });
    await expect(otherPage.locator('.user-question-card')).toHaveCount(0);
    // A delayed control snapshot cannot reopen a request that the other client resolved.
    await devices[1].publishControl(sessionA, { questions: { generation: 1, requests: [question] } });
    await expect(otherPage.locator('.user-question-card')).toHaveCount(0);
    expect(devices.flatMap(d => d.requests.filter(r => r.path.endsWith('/questions/answer')))).toHaveLength(1);
  } finally {
    await otherPage.close();
  }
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

test('stopping the Cloud turn closes its unanswered question, including after reload', async ({ page }) => {
  const app = new CloudHarness(page);
  const initial = app.controlState(sessionA);
  const questions = { generation: 1, requests: [{
    id: 'pending', session: sessionA, questions: [{ id: 'plan', title: 'Which plan?' }],
  }] };
  app.controlSnapshots.set(sessionA, { ...initial, data: {
    ...initial.data, status: 'running', active_task_id: 'asking-run', questions,
  } });
  await app.install();
  await page.goto(`${authOrigin}/cloud/session/${sessionA}`);
  const card = page.locator('.user-question-card');
  await expect(card).toContainText('Which plan?');
  await app.publishControl(sessionA, { status: 'stopping' });
  await expect(card).toHaveCount(0);
  await app.publishControl(sessionA, { status: 'idle', active_task_id: null, questions });
  await page.reload();
  await expect(page.locator('#task')).toBeVisible();
  await expect(card).toHaveCount(0);
  expect(app.requests.filter(r => r.path.endsWith('/questions/answer'))).toHaveLength(0);
});
