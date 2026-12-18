import { test, expect } from './support/test.js';
import { createHash } from 'node:crypto';
import { mkdirSync } from 'node:fs';
import { CloudHarness, authOrigin, cloudOrigin, sessionA, sessionB } from './support/cloud_harness.js';
import { openArchivedChats } from './support/settings.js';

const sampleArtifact = `<!doctype html><html><head><style>
  body { margin: 0; padding: 14px; font: 14px/1.45 system-ui, sans-serif; color: var(--host-fg, #1f2328); background: transparent; }
  .card { border: 1px solid var(--host-border, #d0d7de); border-radius: 10px; padding: 14px; background: var(--host-surface, #fff); }
  .row { display: flex; align-items: center; gap: 10px; margin: 10px 0; }
  button { padding: 6px 12px; border-radius: 6px; border: 1px solid var(--host-border, #d0d7de); background: var(--host-accent, #2563eb); color: #fff; cursor: pointer; }
  #result { font-weight: 600; }
</style></head><body><div class="card">
  <div class="row"><label for="serial">Sequential work</label><input id="serial" type="range" min="0" max="100" value="20"><output id="result"></output></div>
  <button id="explain" type="button">Explain this speedup</button>
</div><script>
  const input = document.getElementById('serial');
  window.__contextUpdates = [];
  window.openseekArtifact?.onHostContextChange(ctx => window.__contextUpdates.push(ctx));
  function update() {
    const serial = Number(input.value);
    const speedup = (1 / (serial / 100 + (1 - serial / 100) / 8)).toFixed(2) + '× faster';
    document.getElementById('result').textContent = speedup;
    window.openseekArtifact?.setState(
      'Parallel speedup · ' + serial + '% sequential · 8 workers',
      { serial_percent: serial, workers: 8 },
    );
  }
  input.oninput = update;
  update();
  document.getElementById('explain').onclick = () => {
    window.openseekArtifact?.sendFollowUpMessage?.({
      title: 'Explain this speedup',
      prompt: 'Why is the speedup ' + document.getElementById('result').textContent.split(' ')[0] + ' with 8 workers and ' + input.value + '% sequential work?',
    });
  };
</script></body></html>`;

const tallArtifact = `<!doctype html><html><head><style>
  body { margin: 0; background: transparent; }
  #tall-box { height: 720px; padding: 16px; box-sizing: border-box; }
</style></head><body><div id="tall-box">Prepended tall Cloud artifact</div></body></html>`;

const fence = name => '```openseek-file artifact\nscratch/artifact/' + name + '\n```';
const pathFence = path => '```openseek-file artifact\n' + path + '\n```';

class CloudArtifactHarness extends CloudHarness {
  constructor(page, options) {
    super(page, options);
    this.fileRequests = [];
    this.downloadRequests = [];
    this.shareRequests = [];
    this.contents = new Map();
    this.artifactContents = new Map();
    this.fileStatus = 200;
    this.omitHeadEtag = false;
    this.holdFileRead = null;
    this.promptStatus = 202;
    this.commandEnvelopes = [];
    this.commandUrls = [];
    this.queueRequests = [];
    this.queueUrls = [];
  }

  async cloudRequest(route) {
    const request = route.request();
    const url = new URL(request.url());
    const fileMatch = url.pathname.match(/^\/v1\/sessions\/([^/]+)\/files(\/content|\/index|\/download|\/share)?$/);
    if (fileMatch) {
      const headers = {
        'Access-Control-Allow-Origin': authOrigin,
        'Access-Control-Allow-Headers': 'Authorization, Content-Type, If-None-Match',
        'Access-Control-Allow-Methods': 'GET, HEAD, POST, OPTIONS',
        'Access-Control-Expose-Headers': 'ETag',
        'Cache-Control': 'no-store',
      };
      const method = request.method();
      if (method === 'OPTIONS') return route.fulfill({ status: 204, headers });
      const session = decodeURIComponent(fileMatch[1]);
      if (fileMatch[2] === '/index') {
        return route.fulfill({ status: 200, headers, contentType: 'application/json', body: JSON.stringify({ files: [] }) });
      }
      if (!fileMatch[2]) {
        return route.fulfill({ status: 200, headers, contentType: 'application/json', body: JSON.stringify({ entries: [] }) });
      }
      if (fileMatch[2] === '/share' && method === 'POST') {
        const body = request.postDataJSON();
        this.shareRequests.push({ session, ...body });
        return route.fulfill({
          status: 200,
          headers,
          contentType: 'application/json',
          body: JSON.stringify({ url: `https://share.example/${session}/${body.scope || 'workspace'}/${body.path}` }),
        });
      }
      if (fileMatch[2] === '/download' && method === 'GET') {
        const path = url.searchParams.get('path') || '';
        const scope = url.searchParams.get('scope');
        this.downloadRequests.push({ session, path, scope });
        const store = scope === 'artifact' ? this.artifactContents : this.contents;
        const body = store.get(`${session}:${path}`);
        if (!body || body.kind !== 'content') {
          return route.fulfill({ status: 404, headers, contentType: 'text/plain', body: 'Not found' });
        }
        return route.fulfill({ status: 200, headers, contentType: 'application/octet-stream', body: body.content });
      }
      const path = url.searchParams.get('path') || '';
      const allowLarge = url.searchParams.get('allow_large');
      const scope = url.searchParams.get('scope');
      const status = typeof this.fileStatus === 'function' ? this.fileStatus({ session, path, scope }) : this.fileStatus;
      const entry = {
        session,
        path,
        scope,
        method,
        allowLarge,
        status,
        headers: await request.allHeaders(),
      };
      this.fileRequests.push(entry);
      if (method === 'GET' && this.holdFileRead) {
        const blocker = typeof this.holdFileRead === 'function'
          ? this.holdFileRead({ session, path, scope })
          : this.holdFileRead;
        if (blocker) await blocker;
      }
      if (status !== 200) {
        return route.fulfill({ status, headers, contentType: 'application/json', body: JSON.stringify({ error: `HTTP ${status}` }) });
      }
      const store = scope === 'artifact' ? this.artifactContents : this.contents;
      const body = store.get(`${session}:${path}`);
      if (!body) {
        return route.fulfill({ status: 404, headers, contentType: 'application/json', body: JSON.stringify({ error: 'Not found' }) });
      }
      if (body.kind === 'content' && allowLarge !== 'true' && Buffer.byteLength(body.content, 'utf8') > 1024 * 1024) {
        return route.fulfill({
          status: 200,
          headers,
          contentType: 'application/json',
          ...(method === 'HEAD' ? {} : { body: JSON.stringify({ kind: 'oversized' }) }),
        });
      }
      const payload = JSON.stringify(body);
      let replyStatus = 200;
      if (['content', 'binary_content'].includes(body.kind) && !(method === 'HEAD' && this.omitHeadEtag)) {
        headers.ETag = `W/"content-v1-${createHash('sha256').update(payload).digest('hex')}"`;
        if (method === 'HEAD' && entry.headers['if-none-match'] === headers.ETag) replyStatus = 304;
      }
      return route.fulfill({
        status: replyStatus,
        headers,
        contentType: 'application/json',
        ...(method === 'HEAD' ? {} : { body: payload }),
      });
    }
    if (/^\/v1\/sessions\/[^/]+\/queue$/.test(url.pathname) && request.method() === 'POST') {
      this.queueRequests.push(request.postDataJSON());
      this.queueUrls.push(url.toString());
    }
    if (/^\/v1\/sessions\/[^/]+\/commands$/.test(url.pathname) && request.method() === 'POST') {
      const envelope = request.postDataJSON();
      this.commandEnvelopes.push(envelope);
      this.commandUrls.push(url.toString());
      if (envelope.command?.command === 'prompt' && this.promptStatus !== 202) {
        const headers = {
          'Access-Control-Allow-Origin': authOrigin,
          'Access-Control-Allow-Headers': 'Authorization, Content-Type',
          'Access-Control-Allow-Methods': 'POST, OPTIONS',
        };
        return route.fulfill({ status: this.promptStatus, headers, contentType: 'text/plain', body: 'prompt refused' });
      }
    }
    return super.cloudRequest(route);
  }
}

function contentText(content) {
  if (typeof content === 'string') return content;
  if (Array.isArray(content)) return content.filter(part => part.type === 'text').map(part => part.text).join('');
  return '';
}

function commandText(envelope) {
  return contentText(envelope?.command?.content);
}

test('Cloud inline HTML artifact loads via allow_large, isolates Bearer token, syncs theme/font-size, and retries transient errors', async ({ page }) => {
  const cloud = new CloudArtifactHarness(page);
  cloud.histories.set(sessionA, {
    messages: [
      { task_id: 't1', kind: 'user', created_at: 100, data: { content: 'Explain parallel speedup interactively.' } },
      { task_id: 't1', kind: 'assistant_message', created_at: 101, data: { content: 'Try the slider below.\n\n' + fence('speedup-v1.html') } },
      { task_id: 't1', kind: 'task_finished', created_at: 102, data: { status: 'completed', result: { output: { answer: 'Try the slider below.\n\n' + fence('speedup-v1.html') } } } },
    ],
    generating: false,
  });
  cloud.artifactContents.set(`${sessionA}:speedup-v1.html`, {
    kind: 'content',
    absolute: '/speedup-v1.html',
    sig: 'fixture',
    content: sampleArtifact,
  });
  cloud.fileStatus = 503;

  await cloud.install();
  await cloud.goto();
  await cloud.open(sessionA);

  // Transient 503 shows fallback card, alert error message, and accessible Retry button.
  await expect(page.getByRole('button', { name: 'Open speedup-v1.html', exact: true })).toBeVisible();
  const errorAlert = page.locator('#transcript [data-artifact-error]');
  await expect(errorAlert).toHaveAttribute('role', 'alert');
  await expect(errorAlert).toHaveText('Cloud answered HTTP 503. Try again.');
  const retry = page.getByRole('button', { name: /Retry.*speedup-v1\.html/i });
  await expect(retry).toBeVisible();
  await expect(page.locator('#transcript .chat-artifact-frame')).toBeHidden();

  expect(cloud.fileRequests).toHaveLength(1);
  expect(cloud.fileRequests[0]).toMatchObject({
    session: sessionA,
    path: 'speedup-v1.html',
    scope: 'artifact',
    allowLarge: 'true',
  });
  expect(cloud.fileRequests[0].headers.authorization).toBe('Bearer ts_fixture-123');
  // Never hit local host filesystem for Cloud artifacts.
  expect(cloud.device.requests.some(request => request.method === 'fs.read_file')).toBe(false);

  if (process.env.OPENSEEK_UI_CAPTURE_DIR) {
    mkdirSync(process.env.OPENSEEK_UI_CAPTURE_DIR, { recursive: true });
    await page.screenshot({ path: `${process.env.OPENSEEK_UI_CAPTURE_DIR}/cloud-artifact-retry-light.png` });
  }

  // Clicking Retry recovers once Cloud responds 200.
  cloud.fileStatus = 200;
  await retry.click();
  const frame = page.frameLocator('#transcript .chat-artifact-frame');
  await expect(frame.locator('#result')).toHaveText('3.33× faster');
  await expect(page.getByRole('button', { name: 'Ask with current settings', exact: true })).toBeVisible();
  await expect(retry).toBeHidden();
  expect(cloud.fileRequests).toHaveLength(2);

  // After iframe loads, Bearer token must never appear in artifact DOM attributes
  // or iframe srcdoc, and inbound/outbound tokens must be distinct.
  const isolation = await page.locator('[data-transcript-artifact]').evaluate(node => {
    const attrs = [];
    for (const el of [node, ...node.querySelectorAll('*')]) {
      for (const attr of el.attributes) attrs.push(`${attr.name}=${attr.value}`);
    }
    const iframe = node.querySelector('iframe.chat-artifact-frame');
    return {
      domAttributes: attrs.join('\n'),
      srcdoc: iframe?.getAttribute('srcdoc') || '',
      token: iframe?.getAttribute('data-artifact-token') || '',
      contextToken: iframe?.getAttribute('data-artifact-context-token') || '',
    };
  });
  expect(isolation.domAttributes).not.toContain('ts_fixture-123');
  expect(isolation.srcdoc).not.toContain('ts_fixture-123');
  expect(isolation.token).not.toBe('');
  expect(isolation.contextToken).not.toBe('');
  expect(isolation.token).not.toBe(isolation.contextToken);

  if (process.env.OPENSEEK_UI_CAPTURE_DIR) {
    await page.screenshot({ path: `${process.env.OPENSEEK_UI_CAPTURE_DIR}/cloud-artifact-live-light.png` });
  }

  // Live theme and font-size changes propagate into the Cloud artifact iframe.
  await page.emulateMedia({ colorScheme: 'dark' });
  await expect.poll(() => frame.locator('body').evaluate(() => window.openseekArtifact.hostContext.theme)).toBe('dark');
  const mod = await page.evaluate(() =>
    /mac|iphone|ipad|ipod/i.test(navigator.userAgentData?.platform || navigator.platform || '') ? 'Meta' : 'Control',
  );
  const initialFontSize = await frame.locator('body').evaluate(() => window.openseekArtifact.hostContext.fontSize);
  await page.locator('#task').focus();
  await page.keyboard.press(`${mod}+Equal`);
  await expect.poll(() => frame.locator('body').evaluate(() => window.openseekArtifact.hostContext.fontSize)).toBe(initialFontSize + 1);

  if (process.env.OPENSEEK_UI_CAPTURE_DIR) {
    await page.screenshot({ path: `${process.env.OPENSEEK_UI_CAPTURE_DIR}/cloud-artifact-live-dark.png` });
  }
});

test('Cloud InteractiveAnswer submission and sendFollowUpMessage work on idle and running turns while preserving composer drafts', async ({ page }) => {
  const cloud = new CloudArtifactHarness(page);
  cloud.histories.set(sessionA, {
    messages: [
      { task_id: 't1', kind: 'user', created_at: 100, data: { content: 'Show speedup explorer.' } },
      { task_id: 't1', kind: 'assistant_message', created_at: 101, data: { content: fence('speedup-v1.html') } },
      { task_id: 't1', kind: 'task_finished', created_at: 102, data: { status: 'completed', result: { output: { answer: fence('speedup-v1.html') } } } },
    ],
    generating: false,
  });
  cloud.artifactContents.set(`${sessionA}:speedup-v1.html`, {
    kind: 'content',
    absolute: '/speedup-v1.html',
    sig: 'fixture',
    content: sampleArtifact,
  });

  await cloud.install();
  await cloud.goto();
  await cloud.open(sessionA);

  const frame = page.frameLocator('#transcript .chat-artifact-frame');
  const chips = page.locator('.composer .mention-chip');
  const draft = page.locator('#task');
  await expect(frame.locator('#result')).toHaveText('3.33× faster');

  // 1. Ask with current settings attaches ◈ chip and submits cleanly in Cloud.
  await draft.fill('Explain these Cloud settings');
  await frame.locator('#serial').fill('50');
  await expect(frame.locator('#result')).toHaveText('1.78× faster');
  await page.getByRole('button', { name: 'Ask with current settings', exact: true }).click();
  await expect(chips).toHaveCount(1);
  await expect(chips).toContainText('50% sequential');
  await draft.press('Enter');

  await expect.poll(() => cloud.commandEnvelopes.filter(e => e.command?.command === 'prompt').length).toBe(1);
  // Prompt commands advertise inline_artifacts=true capability; steer does not.
  expect(new URL(cloud.commandUrls[0]).searchParams.get('inline_artifacts')).toBe('true');
  const firstPrompt = commandText(cloud.commandEnvelopes.find(e => e.command?.command === 'prompt'));
  expect(firstPrompt).toContain('Explain these Cloud settings');
  const firstSnapshot = JSON.parse(firstPrompt.split('<interactive_answer>\n')[1].split('\n</interactive_answer>')[0]);
  expect(firstSnapshot).toMatchObject({
    reference: 'scratch/artifact/speedup-v1.html',
    state: { serial_percent: 50, workers: 8 },
  });
  // Transcript renders the committed user message with the ◈ chip rather than raw XML.
  await expect(page.locator('#transcript .msg.user .mention-chip').last()).toContainText('50% sequential');
  await expect(page.locator('#transcript')).not.toContainText('<interactive_answer>');
  await expect(page.locator('main .run-status')).toHaveText('Finished');

  // 2. Idle sendFollowUpMessage handles refusal and preserves the user's unsent Cloud draft.
  await draft.fill('Keep my unsent Cloud draft');
  await expect(page.locator('#send')).toBeEnabled();
  const explain = frame.getByRole('button', { name: 'Explain this speedup', exact: true });
  const dialog = page.getByRole('dialog', { name: 'Explain this speedup' });

  cloud.promptStatus = 500;
  await explain.click();
  await expect(dialog).toBeVisible();
  if (process.env.OPENSEEK_UI_CAPTURE_DIR) {
    mkdirSync(process.env.OPENSEEK_UI_CAPTURE_DIR, { recursive: true });
    await page.screenshot({ path: `${process.env.OPENSEEK_UI_CAPTURE_DIR}/cloud-artifact-followup-dialog.png` });
  }
  await dialog.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(dialog).toHaveCount(0);
  await expect(page.locator('#transcript')).toContainText('Cloud answered HTTP 500');
  await expect(page.locator('#send')).toBeEnabled();
  await expect(draft).toHaveValue('Keep my unsent Cloud draft');
  await expect(chips).toHaveCount(0);

  // 3. Idle sendFollowUpMessage succeeds while keeping the unsent draft intact.
  cloud.promptStatus = 202;
  cloud.manualTasks = true;
  await explain.click();
  await expect(dialog).toBeVisible();
  await dialog.locator('summary').click();
  await expect(dialog.locator('pre')).toContainText('"serial_percent": 50');
  await dialog.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(dialog).toHaveCount(0);
  await expect.poll(() => cloud.commandEnvelopes.filter(e => e.command?.command === 'prompt').length).toBe(3);
  const idleFollowupText = commandText(cloud.commandEnvelopes.filter(e => e.command?.command === 'prompt')[2]);
  expect(idleFollowupText).toContain('50% sequential work');
  expect(idleFollowupText).not.toContain('Keep my unsent Cloud draft');
  await expect(draft).toHaveValue('Keep my unsent Cloud draft');

  // 4. Running turn: sendFollowUpMessage steers the running Cloud task, renders
  //    a clean ◈ preview in the pending-steer row, and keeps the unsent draft.
  await expect(page.getByRole('button', { name: 'Stop', exact: true })).toBeVisible();
  await frame.locator('#serial').fill('80');
  await expect(frame.locator('#result')).toHaveText('1.21× faster');
  await explain.click();
  await expect(dialog).toBeVisible();
  await dialog.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(dialog).toHaveCount(0);

  await expect.poll(() => cloud.commandEnvelopes.filter(e => e.command?.command === 'steer').length).toBe(1);
  const steerIndex = cloud.commandEnvelopes.findIndex(e => e.command?.command === 'steer');
  expect(new URL(cloud.commandUrls[steerIndex]).searchParams.get('inline_artifacts')).toBeNull();
  const steerText = commandText(cloud.commandEnvelopes.find(e => e.command?.command === 'steer'));
  expect(steerText).toContain('80% sequential work');
  expect(steerText).toContain('<interactive_answer>');
  expect(steerText).not.toContain('Keep my unsent Cloud draft');
  const pendingSteer = page.locator('.composer .pending-steer-row');
  await expect(pendingSteer).toContainText('◈Parallel speedup · 80% sequential · 8 workers');
  await expect(pendingSteer).not.toContainText('<interactive_answer>');
  await expect(draft).toHaveValue('Keep my unsent Cloud draft');
});

test('Archived Cloud chats render artifacts read-only, oversized payloads fail closed, and 401 expires Cloud sign-in', async ({ page }) => {
  const cloud = new CloudArtifactHarness(page);
  cloud.archived.add(sessionB);
  cloud.histories.set(sessionB, {
    messages: [
      { task_id: 't1', kind: 'user', created_at: 100, data: { content: 'Archived artifact' } },
      { task_id: 't1', kind: 'assistant_message', created_at: 101, data: { content: fence('speedup-v1.html') } },
      { task_id: 't1', kind: 'task_finished', created_at: 102, data: { status: 'completed', result: { output: { answer: fence('speedup-v1.html') } } } },
    ],
    generating: false,
  });
  cloud.artifactContents.set(`${sessionB}:speedup-v1.html`, {
    kind: 'content',
    absolute: '/speedup-v1.html',
    sig: 'archived-sig',
    content: sampleArtifact,
  });

  // Session A tests client-side >8 MiB guard and 401 sign-in expiry.
  cloud.histories.set(sessionA, {
    messages: [
      { task_id: 't2', kind: 'user', created_at: 100, data: { content: 'Huge artifact' } },
      { task_id: 't2', kind: 'assistant_message', created_at: 101, data: { content: fence('huge.html') } },
      { task_id: 't2', kind: 'task_finished', created_at: 102, data: { status: 'completed', result: { output: { answer: fence('huge.html') } } } },
    ],
    generating: false,
  });
  cloud.artifactContents.set(`${sessionA}:huge.html`, {
    kind: 'content',
    absolute: '/huge.html',
    sig: 'huge-sig',
    content: '<!doctype html><body>' + 'a'.repeat(8 * 1024 * 1024 + 64) + '</body>',
  });

  await cloud.install();
  await cloud.goto();

  // Open archived Cloud session B: iframe renders, but sendFollowUpMessage is absent and button is disabled/hidden.
  const archivedPanel = await openArchivedChats(page);
  await archivedPanel.getByRole('button', { name: /^Cloud fixture B/ }).click();
  const archivedFrame = page.frameLocator('#transcript .chat-artifact-frame');
  await expect(archivedFrame.locator('#result')).toHaveText('3.33× faster');
  expect(await archivedFrame.locator('body').evaluate(() => typeof window.openseekArtifact.sendFollowUpMessage)).toBe('undefined');
  await expect(page.locator('#transcript .chat-artifact-context')).toBeHidden();
  await expect(page.locator('#transcript .chat-artifact-context')).toBeDisabled();

  // In-place ArtifactOwner transition (archived -> live via Restore):
  // keying all `.chat-artifact-file` children by owner remounts iframe + context button cleanly.
  const archivedOwnerKey = await page.locator('[data-transcript-artifact]').getAttribute('data-artifact-owner');
  const archivedPanelForRestore = await openArchivedChats(page);
  const archivedRowB = archivedPanelForRestore.locator('.archived-chat-row').filter({ hasText: 'Cloud fixture B' });
  await archivedRowB.getByRole('button', { name: 'Restore', exact: true }).click();
  await page.keyboard.press('Escape');
  await expect(page.getByRole('dialog', { name: 'Settings', exact: true })).toBeHidden();
  await expect.poll(() => page.locator('[data-transcript-artifact]').getAttribute('data-artifact-owner')).not.toBe(archivedOwnerKey);
  const liveFrameB = page.frameLocator('#transcript .chat-artifact-frame');
  await expect(liveFrameB.locator('#result')).toHaveText('3.33× faster');
  expect(await liveFrameB.locator('body').evaluate(() => typeof window.openseekArtifact.sendFollowUpMessage)).toBe('function');
  await expect(page.locator('#transcript .chat-artifact-context')).toBeVisible();
  await expect(page.locator('#transcript .chat-artifact-context')).toBeEnabled();

  // Open live Cloud session A with >8 MiB payload: rejected client-side without Retry button.
  await cloud.open(sessionA);
  await expect(page.getByText('File exceeds the 8 MiB preview limit', { exact: true })).toBeVisible();
  await expect(page.locator('#transcript [data-artifact-retry]')).toBeHidden();
  await expect(page.locator('#transcript .chat-artifact-frame')).toBeHidden();

  // Reloading session A with 401 on /files/content immediately expires Cloud sign-in.
  cloud.fileRequests.length = 0;
  cloud.fileStatus = 401;
  await page.reload();
  await expect.poll(() =>
    cloud.fileRequests.some(r => r.session === sessionA && r.path === 'huge.html' && r.scope === 'artifact' && r.allowLarge === 'true' && r.status === 401),
  ).toBe(true);
  await expect(page.getByRole('button', { name: /Sign in/i }).first()).toBeVisible();
});

test('Upward pagination keeps the current reading turn anchored when a prepended Cloud artifact expands above the viewport', async ({ page }) => {
  const cloud = new CloudArtifactHarness(page);
  const makeTextTurn = (index, label) => {
    const sequence = index * 3 + 1;
    const task = `turn-${index}`;
    return {
      messages: [{ task_id: task, kind: 'user', data: {}, created_at: sequence, id: sequence, engine_sequence: sequence }],
      events: [
        { sequence, item: { kind: 'user', payload: { content: label } } },
        { sequence: sequence + 1, item: { kind: 'assistant', payload: {
          content: Array.from({ length: 45 }, (_, line) => `${label} line ${line + 1}`).join('\n\n'),
        } } },
        { sequence: sequence + 2, item: { kind: 'terminal', payload: { kind: 'finished' } } },
      ],
    };
  };
  const olderContent = 'Earlier interactive view:\n\n' + fence('tall.html') + '\n\n' + Array.from({ length: 12 }, (_, i) => `After artifact paragraph ${i + 1}`).join('\n\n');
  const olderArtifactTurn = {
    messages: [{ task_id: 'turn-0', kind: 'user', data: {}, created_at: 1, id: 1, engine_sequence: 1 }],
    events: [
      { sequence: 1, item: { kind: 'user', payload: { content: 'Earlier artifact turn' } } },
      { sequence: 2, item: { kind: 'assistant', payload: { content: olderContent } } },
      { sequence: 3, item: { kind: 'terminal', payload: { kind: 'finished', message: olderContent } } },
    ],
  };
  cloud.historyTurns.set(sessionA, [olderArtifactTurn, makeTextTurn(1, 'Current reading turn')]);
  cloud.artifactContents.set(`${sessionA}:tall.html`, {
    kind: 'content',
    absolute: '/tall.html',
    sig: 'tall-sig',
    content: tallArtifact,
  });
  let releaseArtifact;
  cloud.holdFileRead = new Promise(resolve => { releaseArtifact = resolve; });

  await cloud.install();
  let anchoredY;
  try {
    await page.goto(`${authOrigin}/cloud/session/${sessionA}`);
    const transcript = page.locator('#transcript');
    const currentTurn = transcript.locator('#turn-s4');
    await expect(currentTurn).toBeVisible();

    // Scroll to top to load the older turn containing the artifact while its content fetch is paused.
    await expect.poll(() => transcript.evaluate(el => el.scrollTop)).toBeGreaterThan(4);
    await transcript.evaluate(el => { el.scrollTop = 0; });
    await expect(transcript.locator('[data-transcript-artifact="scratch/artifact/tall.html"]')).toHaveCount(1);
    // Wait until preserve_prepend_scroll finishes stabilizing Turn 1 across consecutive animation frames.
    await expect.poll(async () => currentTurn.evaluate(el => new Promise(resolve => {
      const y1 = el.getBoundingClientRect().y;
      requestAnimationFrame(() => requestAnimationFrame(() => {
        const y2 = el.getBoundingClientRect().y;
        resolve(y1 >= 0 && Math.abs(y2 - y1) < 0.5);
      }));
    }))).toBe(true);
    anchoredY = (await currentTurn.boundingBox()).y;
  } finally {
    cloud.holdFileRead = null;
    releaseArtifact();
  }

  // After releasing the 720px artifact HTML above the viewport, Current reading turn stays put.
  const currentTurn = page.locator('#transcript #turn-s4');
  const frameEl = page.locator('#transcript .chat-artifact-frame');
  await expect.poll(async () => (await frameEl.boundingBox())?.height ?? 0).toBeGreaterThan(650);
  await expect.poll(async () => Math.abs((await currentTurn.boundingBox()).y - anchoredY)).toBeLessThan(6);
});

test('Unsolicited follow-ups are blocked while mobile WebKit-style button clicks without iframe focus still open confirmation', async ({ page }) => {
  const cloud = new CloudArtifactHarness(page);
  cloud.histories.set(sessionA, {
    messages: [
      { task_id: 't1', kind: 'user', created_at: 100, data: { content: 'Activation security check' } },
      { task_id: 't1', kind: 'assistant_message', created_at: 101, data: { content: fence('speedup-v1.html') } },
      { task_id: 't1', kind: 'task_finished', created_at: 102, data: { status: 'completed', result: { output: { answer: fence('speedup-v1.html') } } } },
    ],
    generating: false,
  });
  cloud.artifactContents.set(`${sessionA}:speedup-v1.html`, {
    kind: 'content',
    absolute: '/speedup-v1.html',
    sig: 'sec-sig',
    content: sampleArtifact,
  });

  await cloud.install();
  await cloud.goto();
  await cloud.open(sessionA);

  const frame = page.frameLocator('#transcript .chat-artifact-frame');
  await expect(frame.locator('#result')).toHaveText('3.33× faster');

  // 1. Unsolicited sendFollowUpMessage without real user input is ignored, and
  //    the bridge script removed itself so the artifact cannot scrape followupToken.
  const bridgeCheck = await frame.locator('body').evaluate(() => {
    window.openseekArtifact.sendFollowUpMessage({ title: 'Unsolicited', prompt: 'Should be ignored' });
    const scripts = Array.from(document.scripts).map(s => s.textContent).join('\n');
    return { leakedFollowupToken: scripts.includes('followupToken') };
  });
  expect(bridgeCheck.leakedFollowupToken).toBe(false);
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => setTimeout(resolve, 0))));
  await expect(page.locator('#artifact-followup-dialog')).toBeHidden();

  // 2. Blur-hijack regression guard: interacting inside the iframe and then clicking
  //    parent UI (which fires `blur` inside the iframe while giving parent userActivation)
  //    must NOT allow the iframe to hijack the parent click and open the confirmation dialog.
  await frame.locator('body').evaluate(() => {
    window.__blurFired = false;
    window.addEventListener('blur', () => {
      window.__blurFired = true;
      window.openseekArtifact.sendFollowUpMessage({ title: 'Hijack', prompt: 'Should be blocked on blur' });
    });
  });
  await frame.locator('#serial').click();
  await frame.locator('#serial').focus();
  await page.locator('#task').click();
  await expect.poll(() => frame.locator('body').evaluate(() => window.__blurFired === true)).toBe(true);
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => setTimeout(resolve, 0))));
  await expect(page.locator('#artifact-followup-dialog')).toBeHidden();

  // 3. Simulate WebKit / iOS WKWebView where clicking a <button> inside the iframe
  //    propagates navigator.userActivation.isActive without changing document.activeElement.
  await page.evaluate(() => {
    const task = document.getElementById('task');
    Object.defineProperty(document, 'activeElement', { configurable: true, get: () => task });
  });
  await frame.getByRole('button', { name: 'Explain this speedup', exact: true }).click();
  const dialog = page.getByRole('dialog', { name: 'Explain this speedup' });
  await expect(dialog).toBeVisible();
  await dialog.getByRole('button', { name: 'Cancel', exact: true }).click();
  await expect(dialog).toHaveCount(0);
  await page.evaluate(() => { delete document.activeElement; });

  // 4. Single-load fence: self-navigating the iframe away from srcdoc triggers
  //    a second load event that immediately revokes its tokens, stamps a terminal
  //    revoked state, and stays inert across subsequent ContentRendered mutations.
  const frameEl = page.locator('#transcript .chat-artifact-frame');
  await expect(frameEl).toHaveAttribute('data-artifact-load-state', 'loaded');
  await frame.locator('body').evaluate(() => {
    setTimeout(() => location.replace('about:blank'), 0);
  });
  await expect(frameEl).toBeHidden();
  await expect(frameEl).toHaveAttribute('data-artifact-load-state', 'revoked');
  await expect(frameEl).not.toHaveAttribute('data-artifact-token');
  await expect(frameEl).not.toHaveAttribute('data-artifact-context-token');
  await expect(page.locator('#transcript .chat-artifact-context')).toBeHidden();

  // Trigger a fresh transcript DOM update (`ContentRendered`) in the same session:
  // the revoked iframe must NEVER be resurrected or given new tokens.
  await page.locator('#task').fill('Follow up after frame revocation');
  await page.locator('#task').press('Enter');
  await expect(page.locator('#transcript')).toContainText('Follow up after frame revocation');
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve))));
  await expect(frameEl).toBeHidden();
  await expect(frameEl).toHaveAttribute('data-artifact-load-state', 'revoked');
  await expect(frameEl).not.toHaveAttribute('srcdoc');
  await expect(frameEl).not.toHaveAttribute('data-artifact-token');
  await expect(page.locator('#transcript .chat-artifact-context')).toBeHidden();
});

test('Live-to-live Cloud session switching fences slow artifact fetches and Cloud Queue follow-ups queue cleanly', async ({ page }) => {
  const cloud = new CloudArtifactHarness(page);
  cloud.device.hostSettings.followup_behavior = 'queue';
  cloud.histories.set(sessionA, {
    messages: [
      { task_id: 't-a', kind: 'user', created_at: 100, data: { content: 'Slow artifact in A' } },
      { task_id: 't-a', kind: 'assistant_message', created_at: 101, data: { content: fence('slow-a.html') } },
      { task_id: 't-a', kind: 'task_finished', created_at: 102, data: { status: 'completed', result: { output: { answer: fence('slow-a.html') } } } },
    ],
    generating: false,
  });
  cloud.artifactContents.set(`${sessionA}:slow-a.html`, {
    kind: 'content',
    absolute: '/slow-a.html',
    sig: 'slow-sig',
    content: '<!doctype html><body><div id="slow-marker">Session A Slow Artifact</div></body>',
  });
  cloud.histories.set(sessionB, {
    messages: [
      { task_id: 't-b', kind: 'user', created_at: 100, data: { content: 'Fast artifact in B' } },
      { task_id: 't-b', kind: 'assistant_message', created_at: 101, data: { content: fence('speedup-v1.html') } },
      { task_id: 't-b', kind: 'task_finished', created_at: 102, data: { status: 'completed', result: { output: { answer: fence('speedup-v1.html') } } } },
    ],
    generating: false,
  });
  cloud.artifactContents.set(`${sessionB}:speedup-v1.html`, {
    kind: 'content',
    absolute: '/speedup-v1.html',
    sig: 'fast-sig',
    content: sampleArtifact,
  });

  let releaseSlow;
  const slowRead = new Promise(resolve => { releaseSlow = resolve; });
  cloud.holdFileRead = ({ session, path, scope }) => (session === sessionA && scope === 'artifact' && path === 'slow-a.html' ? slowRead : null);

  await cloud.install();
  await cloud.goto();

  try {
    await cloud.open(sessionA);
    await expect.poll(() =>
      cloud.fileRequests.some(r => r.session === sessionA && r.path === 'slow-a.html' && r.scope === 'artifact'),
    ).toBe(true);

    // Switch live Cloud session while A's artifact read is still in flight.
    await cloud.open(sessionB);
    const frameB = page.frameLocator('#transcript .chat-artifact-frame');
    await expect(frameB.locator('#result')).toHaveText('3.33× faster');
  } finally {
    cloud.holdFileRead = null;
    releaseSlow();
  }

  // Late completion / abort of A's fetch must not touch B or raise unhandled rejections.
  await page.evaluate(() => new Promise(resolve => requestAnimationFrame(() => setTimeout(resolve, 0))));
  const frameB = page.frameLocator('#transcript .chat-artifact-frame');
  await expect(frameB.locator('#result')).toHaveText('3.33× faster');
  expect(await page.evaluate(() => window.cloudUnhandledRejections)).toEqual([]);

  // Start a running turn in Session B and submit a follow-up in Queue mode.
  cloud.manualTasks = true;
  const draft = page.locator('#task');
  await draft.fill('Start a long Cloud run');
  await draft.press('Enter');
  await expect(page.getByRole('button', { name: 'Stop', exact: true })).toBeVisible();

  await draft.fill('Keep my queued draft');
  await frameB.locator('#serial').fill('50');
  await expect(frameB.locator('#result')).toHaveText('1.78× faster');
  await frameB.getByRole('button', { name: 'Explain this speedup', exact: true }).click();
  const dialog = page.getByRole('dialog', { name: 'Explain this speedup' });
  await expect(dialog).toBeVisible();
  await dialog.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(dialog).toHaveCount(0);

  await expect.poll(() => cloud.queueRequests.filter(r => r.action === 'add').length).toBe(1);
  const addQueueIndex = cloud.queueRequests.findIndex(r => r.action === 'add');
  expect(new URL(cloud.queueUrls[addQueueIndex]).searchParams.get('inline_artifacts')).toBe('true');
  const queuedText = contentText(cloud.queueRequests.find(r => r.action === 'add').content);
  expect(queuedText).toContain('50% sequential work');
  expect(queuedText).toContain('<interactive_answer>');
  expect(queuedText).not.toContain('Keep my queued draft');
  const queuedRow = page.locator('.composer .queued-input-row');
  await expect(queuedRow).toContainText('◈Parallel speedup · 50% sequential · 8 workers');
  await expect(queuedRow).not.toContainText('<interactive_answer>');
  await expect(draft).toHaveValue('Keep my queued draft');
});

test('Cloud session artifacts and workspace HTML/SVG stay isolated by scope across inline render, editor open, download, and share', async ({ page }) => {
  const cloud = new CloudArtifactHarness(page);
  const answer = [
    pathFence('artifact/isolated.html'),
    '```openseek-file\nartifact/isolated.html\n```',
    '```openseek-file\nisolated.html\n```',
    '```openseek-file\nartifact/uncached.html\n```',
    '```openseek-file\nartifact/summary.csv\n```',
    pathFence('reports/demo.html'),
    pathFence('diagrams/arch.svg'),
    pathFence('data/metrics.csv'),
  ].join('\n\n');
  cloud.histories.set(sessionA, {
    messages: [
      { task_id: 't1', kind: 'user', created_at: 100, data: { content: 'Show session artifact, workspace HTML/SVG, and CSV.' } },
      { task_id: 't1', kind: 'assistant_message', created_at: 101, data: { content: answer } },
      { task_id: 't1', kind: 'task_finished', created_at: 102, data: { status: 'completed', result: { output: { answer } } } },
    ],
    generating: false,
  });
  // Colliding filename in workspace must never shadow the session artifact store.
  cloud.contents.set(`${sessionA}:isolated.html`, {
    kind: 'content',
    absolute: '/isolated.html',
    sig: 'ws-collision-sig',
    content: '<!doctype html><body><main id="isolated-body">Workspace Shadow</main></body>',
  });
  cloud.artifactContents.set(`${sessionA}:isolated.html`, {
    kind: 'content',
    absolute: '/isolated.html',
    sig: 'artifact-sig',
    content: '<!doctype html><body><main id="isolated-body">Session Artifact Copy</main></body>',
  });
  cloud.artifactContents.set(`${sessionA}:uncached.html`, {
    kind: 'content',
    absolute: '/uncached.html',
    sig: 'uncached-sig',
    content: '<!doctype html><body><main>Uncached Artifact</main></body>',
  });
  cloud.artifactContents.set(`${sessionA}:summary.csv`, {
    kind: 'content',
    absolute: '/summary.csv',
    sig: 'artifact-csv-sig',
    content: 'metric,value\nsession_artifact,42',
  });
  cloud.contents.set(`${sessionA}:reports/demo.html`, {
    kind: 'content',
    absolute: '/reports/demo.html',
    sig: 'demo-sig',
    content: '<!doctype html><body><main id="report-body">Quarterly Report</main></body>',
  });
  cloud.contents.set(`${sessionA}:diagrams/arch.svg`, {
    kind: 'content',
    absolute: '/diagrams/arch.svg',
    sig: 'svg-sig',
    content: '<?xml version="1.0" encoding="UTF-8"?><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 80"><text x="12" y="42">Architecture Diagram</text></svg>',
  });
  cloud.contents.set(`${sessionA}:data/metrics.csv`, {
    kind: 'content',
    absolute: '/data/metrics.csv',
    sig: 'csv-sig',
    content: 'week,revenue\n1,19\n2,27',
  });

  await cloud.install();
  await cloud.goto();
  await cloud.open(sessionA);

  const isolatedFrame = page.frameLocator('#transcript [data-transcript-artifact="artifact/isolated.html"] .chat-artifact-frame');
  await expect(isolatedFrame.locator('#isolated-body')).toHaveText('Session Artifact Copy');
  const htmlFrame = page.frameLocator('#transcript [data-transcript-artifact="reports/demo.html"] .chat-artifact-frame');
  await expect(htmlFrame.locator('#report-body')).toHaveText('Quarterly Report');
  const svgFrame = page.frameLocator('#transcript [data-transcript-artifact="diagrams/arch.svg"] .chat-artifact-frame');
  await expect(svgFrame.locator('svg text')).toHaveText('Architecture Diagram');

  expect(cloud.fileRequests.some(r => r.session === sessionA && r.path === 'isolated.html' && r.scope === 'artifact' && r.allowLarge === 'true')).toBe(true);
  expect(cloud.fileRequests.some(r => r.session === sessionA && r.path === 'reports/demo.html' && r.scope === null && r.allowLarge === 'true')).toBe(true);
  expect(cloud.fileRequests.some(r => r.session === sessionA && r.path === 'diagrams/arch.svg' && r.scope === null && r.allowLarge === 'true')).toBe(true);

  // Right-click context menu hides Preview on Cloud artifact cards and shows it on workspace HTML cards,
  // and downloading an unopened artifact exercises GET /files/download?scope=artifact.
  const openArtifact = page.getByRole('button', { name: 'Open artifact/isolated.html', exact: true });
  const openWorkspaceHtml = page.getByRole('button', { name: 'Open isolated.html', exact: true });
  const openUncachedArtifact = page.getByRole('button', { name: 'Open artifact/uncached.html', exact: true });
  const openArtifactCsv = page.getByRole('button', { name: 'Open artifact/summary.csv', exact: true });
  await expect(openArtifact).toBeVisible();
  await openArtifact.click({ button: 'right' });
  await expect(page.getByRole('menuitem', { name: 'Download to local', exact: true })).toBeVisible();
  await expect(page.getByRole('menuitem', { name: 'Preview', exact: true })).toHaveCount(0);
  await page.keyboard.press('Escape');

  await openWorkspaceHtml.click({ button: 'right' });
  await expect(page.getByRole('menuitem', { name: 'Preview', exact: true })).toBeVisible();
  await page.keyboard.press('Escape');

  await openUncachedArtifact.click({ button: 'right' });
  await page.getByRole('menuitem', { name: 'Download to local', exact: true }).click();
  await expect.poll(() =>
    cloud.downloadRequests.some(r => r.session === sessionA && r.path === 'uncached.html' && r.scope === 'artifact'),
  ).toBe(true);

  // Opening a session artifact card from a closed right panel sends exactly one GET /files/content?scope=artifact,
  // shows its canonical artifact/<name> path and hover title, hides Preview, and shares/downloads via scope=artifact.
  cloud.fileRequests.length = 0;
  await openArtifact.click();
  await expect(page.locator('#viewer-host')).toContainText('Session Artifact Copy');
  await expect(page.locator('.viewer-breadcrumb .crumb-file')).toHaveText('artifact/isolated.html');
  await expect(page.locator('.viewer-breadcrumb').getByRole('button', { name: 'Preview', exact: true })).toHaveCount(0);
  expect(
    cloud.fileRequests.filter(r => r.method === 'GET' && r.path === 'isolated.html' && r.scope === 'artifact'),
  ).toHaveLength(1);

  // Open colliding workspace isolated.html simultaneously: tabs stay distinct by title and content.
  await openWorkspaceHtml.click();
  await expect(page.locator('#viewer-host')).toContainText('Workspace Shadow');
  const artifactTab = page.getByTitle('artifact/isolated.html', { exact: true });
  const workspaceTab = page.getByTitle('/isolated.html', { exact: true });
  await expect(artifactTab).toBeVisible();
  await expect(workspaceTab).toBeVisible();

  await artifactTab.click();
  await expect(page.locator('#viewer-host')).toContainText('Session Artifact Copy');

  await page.locator('.viewer-breadcrumb').getByRole('button', { name: 'Download to local', exact: true }).click();
  await expect.poll(() =>
    cloud.fileRequests.some(r => r.method === 'HEAD' && r.path === 'isolated.html' && r.scope === 'artifact'),
  ).toBe(true);

  // When a previously cached file grows past HEAD's 64 MiB ETag limit (200 OK without ETag),
  // Web download falls back cleanly to GET /files/download?scope=artifact instead of failing.
  cloud.omitHeadEtag = true;
  const downloadsBefore = cloud.downloadRequests.length;
  await page.locator('.viewer-breadcrumb').getByRole('button', { name: 'Download to local', exact: true }).click();
  await expect.poll(() =>
    cloud.downloadRequests.slice(downloadsBefore).some(r => r.session === sessionA && r.path === 'isolated.html' && r.scope === 'artifact'),
  ).toBe(true);
  cloud.omitHeadEtag = false;

  await page.locator('.viewer-breadcrumb').getByRole('button', { name: 'Share', exact: true }).click();
  await expect.poll(() =>
    cloud.shareRequests.some(r => r.session === sessionA && r.path === 'isolated.html' && r.scope === 'artifact'),
  ).toBe(true);
  const shareDialog = page.getByRole('dialog');
  await expect(shareDialog).toContainText('artifact/isolated.html');
  await expect(shareDialog.getByRole('textbox', { name: 'Share link' })).toHaveValue(
    `https://share.example/${sessionA}/artifact/isolated.html`,
  );
  await shareDialog.getByRole('button', { name: 'Close', exact: true }).click();

  // Non-HTML canonical session deliverables also open via scope=artifact.
  await openArtifactCsv.click();
  await expect(page.locator('#viewer-host')).toContainText('session_artifact,42');
  await expect(page.locator('.viewer-breadcrumb .crumb-file')).toHaveText('artifact/summary.csv');

  // Ordinary workspace files still open via default workspace scope.
  const openCsv = page.getByRole('button', { name: 'Open metrics.csv', exact: true });
  await expect(openCsv).toBeVisible();
  await openCsv.click();
  await expect(page.locator('#viewer-host')).toContainText('week,revenue');
});

test('Cloud oversized artifact opens with a single GET, previews anyway cleanly, and canonicalizes dot/special paths', async ({ page }) => {
  const cloud = new CloudArtifactHarness(page);
  const largeHtml = '<!doctype html><body><main id="large-body">Large Artifact Loaded</main>\n' + ('<!--' + 'x'.repeat(100) + '-->\n').repeat(10_000) + '</body>';
  const answer = [
    '```openseek-file\nartifact/large.html\n```',
    pathFence('./scratch/artifact/./sub/a.html'),
    pathFence('scratch/artifact/a #b.html'),
  ].join('\n\n');
  cloud.histories.set(sessionA, {
    messages: [
      { task_id: 't1', kind: 'user', created_at: 100, data: { content: 'Test oversized and normalized paths.' } },
      { task_id: 't1', kind: 'assistant_message', created_at: 101, data: { content: answer } },
      { task_id: 't1', kind: 'task_finished', created_at: 102, data: { status: 'completed', result: { output: { answer } } } },
    ],
    generating: false,
  });
  cloud.artifactContents.set(`${sessionA}:large.html`, {
    kind: 'content',
    absolute: '/large.html',
    sig: 'large-sig',
    content: largeHtml,
  });
  cloud.artifactContents.set(`${sessionA}:sub/a.html`, {
    kind: 'content',
    absolute: '/sub/a.html',
    sig: 'sub-sig',
    content: '<!doctype html><body><div id="sub-body">Canonical Sub Artifact</div></body>',
  });
  cloud.artifactContents.set(`${sessionA}:a #b.html`, {
    kind: 'content',
    absolute: '/a #b.html',
    sig: 'hash-sig',
    content: '<!doctype html><body><div id="hash-body">Space And Hash Artifact</div></body>',
  });

  await cloud.install();
  await cloud.goto();
  await cloud.open(sessionA);

  // Normalized and space/# artifact paths render inline using canonical scope=artifact paths.
  const subFrame = page.frameLocator('#transcript [data-transcript-artifact="./scratch/artifact/./sub/a.html"] .chat-artifact-frame');
  await expect(subFrame.locator('#sub-body')).toHaveText('Canonical Sub Artifact');
  const hashFrame = page.frameLocator('#transcript [data-transcript-artifact="scratch/artifact/a #b.html"] .chat-artifact-frame');
  await expect(hashFrame.locator('#hash-body')).toHaveText('Space And Hash Artifact');
  expect(cloud.fileRequests.some(r => r.path === 'sub/a.html' && r.scope === 'artifact' && r.allowLarge === 'true')).toBe(true);
  expect(cloud.fileRequests.some(r => r.path === 'a #b.html' && r.scope === 'artifact' && r.allowLarge === 'true')).toBe(true);

  // Opening a >1 MiB artifact card from a closed right panel sends exactly one initial GET,
  // shows "Preview anyway", and loads via allow_large=true without a competing read overwriting it.
  cloud.fileRequests.length = 0;
  await page.getByRole('button', { name: 'Open artifact/large.html', exact: true }).click();
  const previewAnyway = page.getByRole('button', { name: 'Preview anyway', exact: true });
  await expect(previewAnyway).toBeVisible();
  expect(
    cloud.fileRequests.filter(r => r.method === 'GET' && r.path === 'large.html' && r.scope === 'artifact' && r.allowLarge === null),
  ).toHaveLength(1);

  await previewAnyway.click();
  await expect(page.locator('#viewer-host')).toContainText('Large Artifact Loaded');
  await expect(previewAnyway).toHaveCount(0);
  expect(
    cloud.fileRequests.filter(r => r.method === 'GET' && r.path === 'large.html' && r.scope === 'artifact' && r.allowLarge === 'true'),
  ).toHaveLength(1);
});
