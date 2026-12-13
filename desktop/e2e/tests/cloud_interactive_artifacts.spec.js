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

class CloudArtifactHarness extends CloudHarness {
  constructor(page, options) {
    super(page, options);
    this.fileRequests = [];
    this.contents = new Map();
    this.fileStatus = 200;
    this.holdFileRead = null;
    this.promptStatus = 202;
    this.commandEnvelopes = [];
  }

  async cloudRequest(route) {
    const request = route.request();
    const url = new URL(request.url());
    const fileMatch = url.pathname.match(/^\/v1\/sessions\/([^/]+)\/files\/content$/);
    if (fileMatch) {
      const headers = {
        'Access-Control-Allow-Origin': authOrigin,
        'Access-Control-Allow-Headers': 'Authorization, Content-Type, If-None-Match',
        'Access-Control-Allow-Methods': 'GET, HEAD, OPTIONS',
        'Access-Control-Expose-Headers': 'ETag',
        'Cache-Control': 'no-store',
      };
      if (request.method() === 'OPTIONS') return route.fulfill({ status: 204, headers });
      const session = decodeURIComponent(fileMatch[1]);
      const path = url.searchParams.get('path') || '';
      const allowLarge = url.searchParams.get('allow_large');
      const status = typeof this.fileStatus === 'function' ? this.fileStatus({ session, path }) : this.fileStatus;
      const entry = {
        session,
        path,
        allowLarge,
        status,
        headers: await request.allHeaders(),
      };
      this.fileRequests.push(entry);
      if (this.holdFileRead) await this.holdFileRead;
      if (status !== 200) {
        return route.fulfill({ status, headers, contentType: 'application/json', body: JSON.stringify({ error: `HTTP ${status}` }) });
      }
      const body = this.contents.get(`${session}:${path}`);
      if (!body) {
        return route.fulfill({ status: 404, headers, contentType: 'application/json', body: JSON.stringify({ error: 'Not found' }) });
      }
      const payload = JSON.stringify(body);
      if (['content', 'binary_content'].includes(body.kind)) {
        headers.ETag = `W/"content-v1-${createHash('sha256').update(payload).digest('hex')}"`;
      }
      return route.fulfill({ status: 200, headers, contentType: 'application/json', body: payload });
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

function commandText(envelope) {
  const content = envelope?.command?.content;
  if (typeof content === 'string') return content;
  if (Array.isArray(content)) return content.filter(part => part.type === 'text').map(part => part.text).join('');
  return '';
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
  cloud.contents.set(`${sessionA}:scratch/artifact/speedup-v1.html`, {
    kind: 'content',
    absolute: '/scratch/artifact/speedup-v1.html',
    sig: 'fixture',
    content: sampleArtifact,
  });
  cloud.fileStatus = 503;

  await cloud.install();
  await cloud.goto();
  await cloud.open(sessionA);

  // Transient 503 shows fallback card, error message, and Retry button.
  await expect(page.getByRole('button', { name: 'Open speedup-v1.html', exact: true })).toBeVisible();
  await expect(page.getByText('Cloud answered HTTP 503. Try again.', { exact: true })).toBeVisible();
  const retry = page.locator('#transcript [data-artifact-retry]');
  await expect(retry).toBeVisible();
  await expect(page.locator('#transcript .chat-artifact-frame')).toBeHidden();

  expect(cloud.fileRequests).toHaveLength(1);
  expect(cloud.fileRequests[0]).toMatchObject({
    session: sessionA,
    path: 'scratch/artifact/speedup-v1.html',
    allowLarge: 'true',
  });
  expect(cloud.fileRequests[0].headers.authorization).toBe('Bearer ts_fixture-123');
  // Never hit local host filesystem for Cloud artifacts.
  expect(cloud.device.requests.some(request => request.method === 'fs.read_file')).toBe(false);

  // Bearer token must never appear in artifact DOM attributes.
  const domAttributes = await page.locator('[data-transcript-artifact]').evaluate(node => {
    const attrs = [];
    for (const el of [node, ...node.querySelectorAll('*')]) {
      for (const attr of el.attributes) attrs.push(`${attr.name}=${attr.value}`);
    }
    return attrs.join('\n');
  });
  expect(domAttributes).not.toContain('ts_fixture-123');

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
  cloud.contents.set(`${sessionA}:scratch/artifact/speedup-v1.html`, {
    kind: 'content',
    absolute: '/scratch/artifact/speedup-v1.html',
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
  // Transcript renders the committed user message with the ◈ chip rather than raw XML.
  await expect(page.locator('#transcript .msg.user .mention-chip').last()).toContainText('50% sequential');
  await expect(page.locator('#transcript')).not.toContainText('<interactive_answer>');

  // 2. Idle sendFollowUpMessage handles refusal and preserves the user's unsent Cloud draft.
  await draft.fill('Keep my unsent Cloud draft');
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
  //    a clean ◈ preview in the pending-steer panel, and keeps the unsent draft.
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
  const pendingSteer = page.locator('.composer .pending-steer-panel, .composer .composer-context');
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
  cloud.contents.set(`${sessionB}:scratch/artifact/speedup-v1.html`, {
    kind: 'content',
    absolute: '/scratch/artifact/speedup-v1.html',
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
  cloud.contents.set(`${sessionA}:scratch/artifact/huge.html`, {
    kind: 'content',
    absolute: '/scratch/artifact/huge.html',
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

  // Open live Cloud session A with >8 MiB payload: rejected client-side without Retry button.
  await page.getByRole('button', { name: 'Cloud', exact: true }).click();
  await cloud.open(sessionA);
  await expect(page.getByText('File exceeds the 8 MiB preview limit', { exact: true })).toBeVisible();
  await expect(page.locator('#transcript [data-artifact-retry]')).toBeHidden();
  await expect(page.locator('#transcript .chat-artifact-frame')).toBeHidden();

  // Reloading session A with 401 on /files/content immediately expires Cloud sign-in.
  cloud.fileStatus = 401;
  cloud.histories.set(sessionA, {
    messages: [
      { task_id: 't3', kind: 'user', created_at: 100, data: { content: 'Unauthorized artifact' } },
      { task_id: 't3', kind: 'assistant_message', created_at: 101, data: { content: fence('auth.html') } },
      { task_id: 't3', kind: 'task_finished', created_at: 102, data: { status: 'completed', result: { output: { answer: fence('auth.html') } } } },
    ],
    generating: false,
  });
  await page.reload();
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
  cloud.contents.set(`${sessionA}:scratch/artifact/tall.html`, {
    kind: 'content',
    absolute: '/scratch/artifact/tall.html',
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
  cloud.contents.set(`${sessionA}:scratch/artifact/speedup-v1.html`, {
    kind: 'content',
    absolute: '/scratch/artifact/speedup-v1.html',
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
  await expect(page.locator('#artifact-followup-dialog')).toBeHidden();

  // 2. Blur-hijack regression guard: interacting inside the iframe and then clicking
  //    parent UI (which fires `blur` inside the iframe while giving parent userActivation)
  //    must NOT allow the iframe to hijack the parent click and open the confirmation dialog.
  await frame.locator('body').evaluate(() => {
    window.addEventListener('blur', () => {
      window.openseekArtifact.sendFollowUpMessage({ title: 'Hijack', prompt: 'Should be blocked on blur' });
    });
  });
  await frame.locator('#serial').click();
  await page.locator('#task').click();
  await expect(page.locator('#artifact-followup-dialog')).toBeHidden();

  // 3. Simulate WebKit / iOS WKWebView where clicking a <button> inside the iframe
  //    propagates navigator.userActivation.isActive without changing document.activeElement.
  await page.evaluate(() => {
    const task = document.getElementById('task');
    Object.defineProperty(document, 'activeElement', { configurable: true, get: () => task });
  });
  await frame.getByRole('button', { name: 'Explain this speedup', exact: true }).click();
  await expect(page.getByRole('dialog', { name: 'Explain this speedup' })).toBeVisible();
});
