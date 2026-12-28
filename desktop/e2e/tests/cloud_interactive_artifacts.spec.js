import { test, expect } from './support/test.js';
import { createHash } from 'node:crypto';
import { CloudHarness, authOrigin, sessionA } from './support/cloud_harness.js';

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

class CloudArtifactHarness extends CloudHarness {
  constructor(page, options) {
    super(page, options);
    this.fileRequests = [];
    this.artifactContents = new Map();
    this.fileStatus = 200;
    this.holdFileRead = null;
    this.promptStatus = 202;
    this.commandEnvelopes = [];
  }

  async cloudRequest(route) {
    const request = route.request();
    const url = new URL(request.url());
    const fileMatch = url.pathname.match(/^\/v1\/sessions\/([^/]+)\/files(\/content|\/index)?$/);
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
      const body = this.artifactContents.get(`${session}:${path}`);
      if (!body) {
        return route.fulfill({ status: 404, headers, contentType: 'application/json', body: JSON.stringify({ error: 'Not found' }) });
      }
      const payload = JSON.stringify(body);
      if (body.kind === 'content') {
        headers.ETag = `W/"content-v1-${createHash('sha256').update(payload).digest('hex')}"`;
      }
      return route.fulfill({
        status: 200,
        headers,
        contentType: 'application/json',
        ...(method === 'HEAD' ? {} : { body: payload }),
      });
    }
    if (/^\/v1\/sessions\/[^/]+\/commands$/.test(url.pathname) && request.method() === 'POST') {
      const envelope = request.postDataJSON();
      this.commandEnvelopes.push(envelope);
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
  expect(cloud.device.requests.some(request => request.method === 'fs.read_file')).toBe(false);

  // Clicking Retry recovers once Cloud responds 200.
  cloud.fileStatus = 200;
  await retry.click();
  const frame = page.frameLocator('#transcript .chat-artifact-frame');
  await expect(frame.locator('#result')).toHaveText('3.33× faster');
  await expect(page.getByRole('button', { name: 'Ask with current settings', exact: true })).toBeVisible();
  await expect(retry).toBeHidden();
  expect(cloud.fileRequests).toHaveLength(2);

  // Bearer token must never appear in artifact DOM attributes or iframe srcdoc.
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
  const firstPrompt = commandText(cloud.commandEnvelopes.find(e => e.command?.command === 'prompt'));
  expect(firstPrompt).toContain('Explain these Cloud settings');
  const firstSnapshot = JSON.parse(firstPrompt.split('<interactive_answer>\n')[1].split('\n</interactive_answer>')[0]);
  expect(firstSnapshot).toMatchObject({
    reference: 'scratch/artifact/speedup-v1.html',
    state: { serial_percent: 50, workers: 8 },
  });
  await expect(page.locator('#transcript .msg.user .mention-chip').last()).toContainText('50% sequential');
  await expect(page.locator('#transcript')).not.toContainText('<interactive_answer>');
  await expect(page.locator('#transcript')).toContainText('calculation complete.');
  await expect(page.getByRole('button', { name: 'Stop', exact: true })).toHaveCount(0);

  // 2. Idle sendFollowUpMessage succeeds while keeping the unsent draft intact.
  await draft.fill('Keep my unsent Cloud draft');
  await expect(page.locator('#send')).toBeEnabled();
  const explain = frame.getByRole('button', { name: 'Explain this speedup', exact: true });
  const dialog = page.getByRole('dialog', { name: 'Explain this speedup' });

  cloud.manualTasks = true;
  await explain.click();
  await expect(dialog).toBeVisible();
  await dialog.locator('summary').click();
  await expect(dialog.locator('pre')).toContainText('"serial_percent": 50');
  await dialog.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(dialog).toHaveCount(0);
  await expect.poll(() => cloud.commandEnvelopes.filter(e => e.command?.command === 'prompt').length).toBe(2);
  const idleFollowupText = commandText(cloud.commandEnvelopes.filter(e => e.command?.command === 'prompt')[1]);
  expect(idleFollowupText).toContain('50% sequential work');
  expect(idleFollowupText).not.toContain('Keep my unsent Cloud draft');
  await expect(draft).toHaveValue('Keep my unsent Cloud draft');

  // 3. Running turn: sendFollowUpMessage steers the running Cloud task and keeps the unsent draft.
  await expect(page.getByRole('button', { name: 'Stop', exact: true })).toBeVisible();
  await frame.locator('#serial').fill('80');
  await expect(frame.locator('#result')).toHaveText('1.21× faster');
  await explain.click();
  await expect(dialog).toBeVisible();
  await dialog.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(dialog).toHaveCount(0);

  await expect.poll(() => cloud.commandEnvelopes.filter(e => e.command?.command === 'steer').length).toBe(1);
  const steerText = commandText(cloud.commandEnvelopes.find(e => e.command?.command === 'steer'));
  expect(steerText).toContain('80% sequential work');
  expect(steerText).toContain('<interactive_answer>');
  expect(steerText).not.toContain('Keep my unsent Cloud draft');
  const pendingSteer = page.locator('.composer .pending-steer-row');
  await expect(pendingSteer).toContainText('◈Parallel speedup · 80% sequential · 8 workers');
  await expect(pendingSteer).not.toContainText('<interactive_answer>');
  await expect(draft).toHaveValue('Keep my unsent Cloud draft');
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

    await expect.poll(() => transcript.evaluate(el => el.scrollTop)).toBeGreaterThan(4);
    await transcript.evaluate(el => { el.scrollTop = 0; });
    await expect(transcript.locator('[data-transcript-artifact="scratch/artifact/tall.html"]')).toHaveCount(1);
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

  const currentTurn = page.locator('#transcript #turn-s4');
  const frameEl = page.locator('#transcript .chat-artifact-frame');
  await expect.poll(async () => (await frameEl.boundingBox())?.height ?? 0).toBeGreaterThan(650);
  await expect.poll(async () => Math.abs((await currentTurn.boundingBox()).y - anchoredY)).toBeLessThan(6);
});
