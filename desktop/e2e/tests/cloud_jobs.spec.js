import { test, expect } from './support/test.js';
import { authOrigin, cloudOrigin, CloudHarness, sessionA } from './support/cloud_harness.js';

test('Cloud Jobs lists the current instance and stops only the selected job', async ({ page }) => {
  const app = new CloudHarness(page);
  await app.install();
  let live = false;
  const jobs = ['build', 'watch'].map(id => ({
    schema_version: 1, generation: 'runtime-a', id, revision: 1, command: id,
    state: { kind: 'running' }, started_at_ms: 1000, backgrounded_at_ms: 1000,
    output_persistent: false, output_bytes: 0, output_chars: 0,
    output_truncated: false, invalid_utf8: false,
  }));
  const stops = [];
  let snapshots = 0;
  await page.route(`${cloudOrigin}/v1/sessions/${sessionA}/commands`, async route => {
    if (route.request().method() !== 'POST') return route.fallback();
    const { command } = route.request().postDataJSON();
    const headers = { 'Access-Control-Allow-Origin': authOrigin };
    if (command.command === 'jobs_snapshot') {
      snapshots++;
      if (!live) return route.fulfill({ status: 409, headers, json: { accepted: false, error: 'instance_not_running' } });
      // SSE may precede the HTTP acknowledgement.
      await app.emitSessionEvent(sessionA, 'jobs_snapshot', { request_id: command.request_id, jobs });
    } else if (command.command === 'job_stop') {
      stops.push(command);
    } else {
      return route.fallback();
    }
    return route.fulfill({ status: 202, headers, json: { accepted: true } });
  });
  await app.goto();
  await app.open();
  await page.locator('.right-panel-toggle').click();
  await page.locator('.dock-launcher').getByRole('button', { name: /^Jobs / }).click();
  const panel = page.locator('.jobs-panel');
  await expect.poll(() => snapshots).toBeGreaterThan(0);
  await expect(panel.locator('.jobs-empty')).toBeVisible();
  await expect(panel.locator('.jobs-error')).toHaveCount(0);
  live = true;
  await panel.getByRole('button', { name: 'Refresh', exact: true }).click();
  await panel.locator('.jobs-row').filter({ hasText: 'watch' }).click();
  const stop = panel.locator('.jobs-stop');
  await stop.click();
  await expect.poll(() => stops.length).toBe(1);
  const { request_id, generation, job_id } = stops[0];
  expect([generation, job_id]).toEqual(['runtime-a', 'watch']);
  await app.emitSessionEvent(sessionA, 'job_stop_result', { request_id: 'unrelated', generation, job_id, outcome: 'stopped' });
  await expect(stop).toBeDisabled();
  jobs[1].state = { kind: 'stopped', reason: 'user' };
  await app.emitSessionEvent(sessionA, 'job_stop_result', { request_id, generation, job_id, outcome: 'stopped' });
  await expect(stop).toHaveCount(0);
  await expect(panel.locator('.jobs-detail-title')).toContainText('watch');
  await panel.locator('.jobs-row').filter({ hasText: 'build' }).click();
  await expect(stop).toBeEnabled();
  expect(stops).toHaveLength(1);
  expect(app.requests.filter(request => request.method === 'POST' && request.path === '/v1/sessions')).toHaveLength(0);
});

test('Cloud Workflows follows the parent job after its child reports', async ({ page }) => {
  const app = new CloudHarness(page);
  await app.install();
  const base = cloudOrigin + '/v1/sessions/' + sessionA;
  const child = sessionA + '-sr-1';
  const job = {
    schema_version: 1, generation: 'runtime', revision: 1, command: 'repo-map',
    state: { kind: 'running' }, started_at_ms: 1, backgrounded_at_ms: 1,
    output_persistent: false, output_bytes: 0, output_chars: 0,
    output_truncated: false, invalid_utf8: false,
  };
  const parent = { ...job, id: 'script', description: 'Map repository', data: {
    ptc_job_id: 'script', ptc_calls: [{ name: 'subagent', arguments: { kind: 'explore', label: 'Architecture' },
      result: { data: { session: child, job_id: 'child' } } }],
  } };
  const scout = { ...job, id: 'child', subagent: { session: child, kind: 'explore', label: 'Architecture',
    launch: { kind: 'script', program: 'program-1', call: 0 }, workspace: { kind: 'in_place' } } };
  await page.route(base + '/commands', async route => {
    const command = route.request().postDataJSON()?.command;
    if (command?.command !== 'jobs_snapshot') return route.fallback();
    await app.emitSessionEvent(sessionA, 'jobs_snapshot', { request_id: command.request_id, jobs: [parent, scout] });
    return route.fulfill({ status: 202, json: { accepted: true } });
  });
  await app.goto();
  await app.open();
  await page.locator('.right-panel-toggle').click();
  await page.getByRole('button', { name: /^Workflows / }).click();
  const panel = page.locator('.workflow-panel');
  const row = panel.getByRole('button', { name: /Architecture/ });
  const parentState = panel.locator('.workflow-run-state');
  const childState = row.locator('.workflow-row-status');
  await expect(childState).toHaveText(/\S/);
  const runningChild = await childState.textContent();
  const runningParent = await parentState.textContent();
  scout.state = { kind: 'exited', code: 0 };
  scout.subagent.outcome = { kind: 'captured' };
  await expect(childState).not.toHaveText(runningChild, { timeout: 10_000 });
  await expect(parentState).toHaveText(runningParent);
  parent.state = { kind: 'exited', code: 0 };
  await expect(parentState).not.toHaveText(runningParent, { timeout: 10_000 });
  await expect(parentState).toBeVisible();
});
