import { test, expect } from './support/test.js';
import { mkdirSync } from 'node:fs';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const sample = `<!doctype html><html><body><label for="serial">Sequential work</label><input id="serial" type="range" min="0" max="100" value="20"><output id="result"></output><button id="explain">Explain this speedup</button><script>
    const input=document.getElementById('serial');
    function update(){const serial=Number(input.value);document.getElementById('result').textContent=(1/(serial/100+(1-serial/100)/8)).toFixed(2)+'× faster';window.openseekArtifact?.setState('Parallel speedup · '+serial+'% sequential · 8 workers',{serial_percent:serial,workers:8});}
    input.oninput=update;update();
    document.getElementById('explain').onclick=()=>window.openseekArtifact.sendFollowUpMessage({title:'Explain this speedup',prompt:'Why is the speedup '+document.getElementById('result').textContent.split(' ')[0]+' with 8 workers and '+input.value+'% sequential work?'});
    </script></body></html>`;
const fence = '```openseek-file artifact\nscratch/artifact/speedup-v1.html\n```';
const sends = app => app.requests.filter(request => ['agent.start', 'agent.steer', 'agent.queue'].includes(request.method));

async function open(page, copies = 1, { native = false } = {}) {
  const app = new DesktopBrowserHarness(page);
  const answer = Array(copies).fill(fence).join('\n\n');
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture: explain parallel speedup.' } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: answer } } },
    { sequence: 3, item: { kind: 'terminal', payload: { kind: 'finished', message: answer } } },
  ];
  app.onRpc('fs.read_file', () => ({
    kind: 'content', absolute: '/workspace/.openseek/sessions/session-1/scratch/artifact/speedup-v1.html', sig: 'fixture', content: sample,
  }));
  await app.install();
  if (native) await app.installNative();
  await app.goto(); await app.openSession();
  await expect(page.getByRole('button', { name: 'Ask with current settings' }).first()).toBeVisible();
  return { app, frame: page.frameLocator('.chat-artifact-frame').nth(0), chips: page.locator('.composer .mention-chip') };
}

function promptIn(value) {
  if (typeof value === 'string' && value.includes('<interactive_answer>')) return value;
  if (value && typeof value === 'object') {
    for (const nested of Object.values(value)) { const found = promptIn(nested); if (found) return found; }
  }
  return null;
}

test('selected component state stays in the draft until the user sends it', async ({ page }) => {
  const { app, frame, chips } = await open(page);
  await page.locator('#task').fill('Explain these settings');
  await frame.locator('#serial').fill('50');
  await expect(frame.locator('#result')).toHaveText('1.78× faster');
  await expect(chips).toHaveCount(0);
  expect(sends(app)).toHaveLength(0);
  await page.locator('[data-transcript-artifact] button.chat-artifact-context').click();
  await expect(chips).toHaveCount(1);
  await expect(chips).toContainText('50% sequential');
  await expect(page.locator('#task')).toHaveValue('Explain these settings');
  expect(sends(app)).toHaveLength(0);
  await frame.locator('#serial').fill('100');
  await expect(chips).toContainText('50% sequential');
  if (process.env.OPENSEEK_UI_CAPTURE_DIR) {
    mkdirSync(process.env.OPENSEEK_UI_CAPTURE_DIR, { recursive: true });
    await page.screenshot({ path: `${process.env.OPENSEEK_UI_CAPTURE_DIR}/artifact-selected-state.png` });
  }
  await page.locator('#task').press('Enter');
  await expect.poll(() => sends(app).length).toBe(1);
  const prompt = promptIn(sends(app)[0].params);
  expect(prompt).toContain('Explain these settings');
  const snapshot = JSON.parse(prompt.split('<interactive_answer>\n')[1].split('\n</interactive_answer>')[0]);
  expect(snapshot.reference).toBe('scratch/artifact/speedup-v1.html');
  expect(snapshot.state.serial_percent).toBe(50);
  expect(snapshot.state.workers).toBe(8);
});

test('a component question sends the confirmed snapshot, handles refusal, and preserves the composer draft', async ({ page }) => {
  const { app, frame, chips } = await open(page);
  const draft = page.locator('#task');
  await draft.fill('A separate draft');
  await frame.locator('#serial').fill('50');
  await expect(frame.locator('#result')).toHaveText('1.78× faster');
  const explain = frame.getByRole('button', { name: 'Explain this speedup' });
  const dialog = page.getByRole('dialog', { name: 'Explain this speedup' });
  await explain.click();
  await expect(dialog).toBeVisible();
  await expect(dialog).toContainText('50% sequential work');
  expect(sends(app)).toHaveLength(0);
  await dialog.getByRole('button', { name: 'Cancel' }).click();
  await expect(dialog).toHaveCount(0);
  expect(sends(app)).toHaveLength(0);

  // A refused artifact follow-up leaves the composer draft available.
  app.rpcErrors.set('agent.start', 'Follow-up refused');
  await explain.click();
  await dialog.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(page.locator('.notification').filter({ hasText: 'Follow-up refused' })).toBeVisible();
  await expect(draft).toHaveValue('A separate draft');
  await expect(chips).toHaveCount(0);
  expect(sends(app)).toHaveLength(1);
  app.rpcErrors.delete('agent.start');

  await explain.click();
  await expect(dialog).toBeVisible();
  await frame.locator('body').evaluate(() => {
    window.openseekArtifact.setState('Later settings', { serial_percent: 100, workers: 8 });
  });
  await dialog.locator('summary').click();
  await expect(dialog.locator('pre')).toContainText('"serial_percent": 50');
  if (process.env.OPENSEEK_UI_CAPTURE_DIR) {
    mkdirSync(process.env.OPENSEEK_UI_CAPTURE_DIR, { recursive: true });
    await page.screenshot({ path: `${process.env.OPENSEEK_UI_CAPTURE_DIR}/artifact-followup-confirmation.png` });
  }
  await dialog.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(dialog).toHaveCount(0);
  await expect.poll(() => sends(app).length).toBe(2);
  const prompt = promptIn(sends(app)[1].params);
  expect(prompt).toContain('50% sequential work');
  expect(prompt).not.toContain('A separate draft');
  const snapshot = JSON.parse(prompt.split('<interactive_answer>\n')[1].split('\n</interactive_answer>')[0]);
  expect(snapshot.reference).toBe('scratch/artifact/speedup-v1.html');
  expect(snapshot.state).toMatchObject({ serial_percent: 50, workers: 8 });
  await expect(draft).toHaveValue('A separate draft');
  await expect(chips).toHaveCount(0);
});

test('an artifact follow-up hides and restores the native browser view', async ({ page }) => {
  const { app, frame } = await open(page, 1, { native: true });
  await app.openReview();
  await app.openSession();
  await page.getByTitle('New tab', { exact: true }).click();
  await page.getByRole('menu', { name: 'New tab', exact: true })
    .getByRole('menuitem', { name: 'Browse', exact: true }).click();
  await page.locator('#browser-address-input').fill('https://example.com');
  await page.locator('#browser-address-input').press('Enter');
  const visible = () => app.requests.filter(request => request.method === 'browser.set_visible').at(-1)?.params.visible;
  await expect.poll(visible).toBe(true);

  await frame.getByRole('button', { name: 'Explain this speedup' }).click();
  const dialog = page.getByRole('dialog', { name: 'Explain this speedup' });
  await expect(dialog).toBeVisible();
  await expect.poll(visible).toBe(false);

  await dialog.getByRole('button', { name: 'Cancel' }).click();
  await expect(dialog).toHaveCount(0);
  await expect.poll(visible).toBe(true);
});

test('a refused artifact follow-up leaves the composer draft available', async ({ page }) => {
  const { app, frame, chips } = await open(page);
  app.rpcErrors.set('agent.start', 'Follow-up refused');
  const draft = page.locator('#task');
  await draft.fill('A separate draft');
  await frame.getByRole('button', { name: 'Explain this speedup' }).click();
  const dialog = page.getByRole('dialog', { name: 'Explain this speedup' });
  await dialog.getByRole('button', { name: 'Send', exact: true }).click();
  await expect(page.locator('.notification').filter({ hasText: 'Follow-up refused' })).toBeVisible();
  await expect(draft).toHaveValue('A separate draft');
  await expect(chips).toHaveCount(0);
  expect(sends(app)).toHaveLength(1);
});
