import { test, expect } from './support/test.js';
import { CloudHarness, cloudOrigin, sessionA, sessionB } from './support/cloud_harness.js';

const title = 'Subagent transcripts';

function history(id, question) {
  return { records: [
    { version: 1, id, system_prompt: 'Child system prompt' },
    { sequence: 2, ts: 1000, item: { kind: 'user', payload: { content: question } } },
    { sequence: 5, ts: 1001, item: { kind: 'future_record', payload: {} } },
    { sequence: 7, ts: 1002, item: { kind: 'assistant', payload: { content: 'Child answer' } } },
  ] };
}

async function parentWithReview(page, session, brief) {
  await page.addInitScript(() => localStorage.setItem('openseek.minimal_transcript', 'false'));
  const cloud = new CloudHarness(page);
  cloud.histories.set(session, { generating: false, messages: [
    { task_id: 'parent', kind: 'user', created_at: 1, data: { content: 'Parent question' } },
    { task_id: 'parent', kind: 'tool_call', created_at: 2, data: { id: 'r', name: 'review', arguments: '{}' } },
    { task_id: 'parent', kind: 'tool_result', created_at: 3, data: { tool_call_id: 'r', tool_name: 'review', content: 'Done', brief, is_error: false } },
  ] });
  return cloud;
}

async function expandReview(page) {
  const chips = page.locator('#transcript .subrun-chip');
  await chips.first().locator('xpath=ancestor::details[1]/summary').click();
  return chips;
}

test('open a saved Cloud transcript only from its parent tool card', async ({ page }) => {
  const cloud = await parentWithReview(page, sessionA, 'review sr-2 (1 finding)');
  await cloud.install();
  const base = `${cloudOrigin}/v1/sessions/${sessionA}/subagents`;
  const child = `${sessionA}-sr-2`;
  const calls = [];
  await page.route(base + '**', async route => {
    const request = route.request();
    calls.push([request.url(), request.method(), await request.headerValue('authorization')]);
    return route.fulfill({ json: history(child, 'Child question') });
  });
  await cloud.goto(); await cloud.open();
  await page.locator('#task').fill('Unsent parent draft');
  expect(calls).toEqual([]);
  await expect(page.getByRole('button', { name: title, exact: true })).toHaveCount(0);
  const chips = await expandReview(page);
  await chips.click();
  const dialog = page.getByRole('dialog', { name: /Subagent transcripts · sr-2/ });
  await expect(dialog.getByRole('button', { name: title, exact: true })).toHaveCount(0);
  await expect(dialog).toContainText('Child question');
  await expect(dialog).toContainText('Child answer');
  await expect(dialog.getByRole('textbox')).toHaveCount(0);
  await page.keyboard.press('Escape');
  await expect(dialog).toHaveCount(0);
  await expect(page.locator('#task')).toHaveValue('Unsent parent draft');
  expect(calls).toEqual([[base + '/' + child, 'GET', 'Bearer ts_fixture-123']]);
  expect(cloud.hostRequests.some(r => r.method === 'session.load' && r.params.session === child)).toBe(false);
});

test('retry a saved child transcript from an archived Cloud parent', async ({ page }) => {
  const cloud = await parentWithReview(page, sessionB, 'review sr-1');
  cloud.archived.add(sessionB);
  await cloud.install();
  const child = sessionB + '-sr-1';
  let attempts = 0;
  await page.route(`${cloudOrigin}/v1/sessions/${sessionB}/subagents/${child}`, route => {
    attempts++;
    if (attempts === 1) return route.fulfill({ status: 503, json: { error: 'unavailable' } });
    return route.fulfill({ json: history(child, 'Archived child') });
  });
  await cloud.goto();
  await page.getByRole('button', { name: 'Settings', exact: true }).click();
  await page.getByRole('tab', { name: 'Archive', exact: true }).click();
  await page.getByRole('tabpanel', { name: 'Archive' }).getByRole('button', { name: /^Cloud fixture B/ }).click();
  const chips = await expandReview(page);
  await chips.click();
  const dialog = page.getByRole('dialog', { name: /Subagent transcripts · sr-1/ });
  await dialog.getByRole('button', { name: 'Retry', exact: true }).click();
  await expect(dialog).toContainText('Archived child');
});

test('Workflows restores a script run and opens its child from a Cloud chat', async ({ page }) => {
  const app = new CloudHarness(page);
  await app.install();
  const child = sessionA + '-sr-1';
  const base = cloudOrigin + '/v1/sessions/' + sessionA;
  const trace = { ptc_job_id: 'script-job', ptc_calls: [{
    name: 'subagent', arguments: { kind: 'explore', label: 'Map architecture' },
    status: 'done', result: { data: { job_id: 'child-job', session: child } },
  }] };
  const items = [
    { kind: 'assistant', payload: { content: '', tool_calls: [
      { id: 'call', name: 'mbtx', arguments: JSON.stringify({ filename: '@builtin/repo-map.mbtx' }) },
    ] } },
    { kind: 'tool_result', payload: { tool_call_id: 'call', tool_name: 'mbtx', content: 'Background job', is_error: false, data: trace } },
    { kind: 'runtime_notice', payload: { content: 'background job script-job finished (exit=0): repo-map' } },
  ];
  await page.addInitScript(() => localStorage.setItem('openseek.minimal_transcript', 'false'));
  let reads = 0;
  await page.route(base + '/messages**', route => {
    reads++;
    expect(new URL(route.request().url()).searchParams.get('view')).toBe('detail');
    return route.fulfill({ json: {
      page: { offset: 0 }, messages: [], generating: false,
      session: { events: items.map((item, index) => ({ sequence: index + 1, item })) },
    } });
  });
  await page.route(base + '/subagents/' + child, route => route.fulfill({
    json: history(child, 'Identify the entry point'),
  }));
  await app.goto();
  await app.open();
  await expect(page.locator('#transcript')).toContainText('repo-map');
  const chatReads = reads;
  await page.getByRole('button', { name: 'Show panel', exact: true }).click();
  await page.getByRole('button', { name: /^Workflows / }).click();
  const panel = page.locator('.workflow-panel');
  await expect(panel).toContainText('@builtin/repo-map.mbtx');
  await expect(panel).toContainText('finished');
  expect(reads).toBe(chatReads);
  await panel.getByRole('button', { name: /Map architecture/ }).click();
  await expect(page.getByRole('dialog', { name: /Subagent transcripts/ })).toContainText('Identify the entry point');
});
