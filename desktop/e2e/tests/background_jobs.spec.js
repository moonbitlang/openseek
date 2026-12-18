import { test, expect } from './support/test.js';
import { readFileSync } from 'node:fs';
import { BackgroundJobsHarness } from './support/background_jobs_harness.js';

let app;
test.afterEach(async () => { if (app) await app.cleanup(); app = null; });

async function mount(page) {
  app = new BackgroundJobsHarness(page);
  await app.install(); await app.goto(); await app.openSession(); await app.openJobs();
  await expect(page.locator('#bg-job-output')).toContainText('ready 你好🙂');
}

async function expandHistory(page) {
  const toggle = page.locator('.jobs-history-toggle');
  if (await toggle.getAttribute('aria-expanded') === 'false') await toggle.click();
}

test('real background output follows, pauses, resumes, copies its file and stops', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await mount(page);
  await expect(page.locator('.jobs-row[aria-pressed="true"] .jobs-id')).toHaveAttribute('title', app.liveId);
  await page.getByRole('button', { name: 'Copy job ID', exact: true }).click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe(app.liveId);
  const output = page.locator('#bg-job-output');
  const follow = page.locator('.jobs-toolbar button[aria-pressed]');
  app.write('stdout without newline'); app.write('\nstderr captured\n', true);
  await expect(output).toContainText('stdout without newline');
  await expect(output).toContainText('stderr captured');
  await follow.click();
  await expect(follow).toHaveAttribute('aria-pressed', 'false');
  app.write('while paused\n');
  await expect.poll(() => readFileSync(app.livePath, 'utf8')).toContain('while paused');
  await expect(output).not.toContainText('while paused');
  await follow.click();
  await expect(follow).toHaveAttribute('aria-pressed', 'true');
  await expect(output).toContainText('while paused');
  await page.getByRole('button', { name: 'Copy path', exact: true }).click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe(app.livePath);
  app.write(Array.from({ length: 150 }, (_, i) => `build step ${i} passed\n`).join(''));
  await expect(output).toContainText('build step 149 passed');
  await expect.poll(() => output.evaluate(el => el.scrollHeight - el.scrollTop - el.clientHeight)).toBeLessThan(25);
  await output.evaluate(el => { el.scrollTop = 0; });
  await expect(follow).toHaveAttribute('aria-pressed', 'false');
  const top = await output.evaluate(el => el.scrollTop);
  app.write('new output while reading earlier lines\n');
  await expect.poll(() => readFileSync(app.livePath, 'utf8')).toContain('new output while reading');
  await expect.poll(() => output.evaluate(el => el.scrollTop)).toBe(top);

  // Page reconnect recovers retained job identity and folded history.
  app.write('persist across reconnect\n');
  await expect.poll(() => readFileSync(app.livePath, 'utf8')).toContain('persist across reconnect');
  await page.reload(); await app.openSession(); await app.openJobs();
  await expect(output).toContainText('persist across reconnect');
  await expect(page.getByRole('button', { name: /Earlier failing test run/ })).toHaveCount(0);
  await expandHistory(page);
  await expect(page.getByRole('button', { name: /Earlier failing test run/ })).toBeVisible();

  await page.locator('button.jobs-stop').click();
  await expect(page.locator('button.jobs-stop')).toBeHidden();
  expect(app.requests.filter(request => request.method === 'jobs.stop').map(request => request.params.generation)).toEqual(['runtime-new']);
  expect(readFileSync(app.livePath, 'utf8')).toContain('stderr captured');
  const stop = app.requests.find(r => r.method === 'jobs.stop');
  expect(stop.params).toMatchObject({ scope: { session: 'session-1', workspace: '/workspace' }, generation: 'runtime-new', job_id: app.liveId });
  expect(app.requests.filter(r => r.method === 'jobs.read').every(r => r.params.limit <= 65536)).toBe(true);
});

test('a controllable job without a log still exposes Stop and its full ID', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  app = new BackgroundJobsHarness(page);
  app.jobs[0].output_path = null;
  app.jobs[0].job.output_file = null;
  await app.install(); await app.goto(); await app.openSession(); await app.openJobs();
  await expect(page.getByRole('button', { name: 'Copy path', exact: true })).toHaveCount(0);
  await expect(page.locator('.jobs-output-note')).toHaveText(/\S/);
  await page.getByRole('button', { name: 'Copy job ID', exact: true }).click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe(app.liveId);
  await expect(page.locator('#bg-job-output')).toHaveCount(0);
  await page.locator('button.jobs-stop').click();
  await expect(page.locator('button.jobs-stop')).toBeHidden();
  expect(app.requests.filter(request => request.method === 'jobs.stop').map(request => request.params.generation)).toEqual(['runtime-new']);
});

test('jobs with colliding UUID suffixes remain distinguishable and copy their full IDs', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  app = new BackgroundJobsHarness(page);
  const otherId = '0194e3c1-2346-7abc-8def-abcd456789ab';
  const other = app.view('runtime-new', otherId, app.oldPath, { kind: 'exited', code: 0 });
  other.job.description = 'Same short suffix';
  app.jobs.push(other);
  await app.install(); await app.goto(); await app.openSession(); await app.openJobs();
  await expandHistory(page);
  const live = page.locator('.jobs-row').getByTitle(app.liveId, { exact: true });
  const otherLabel = page.locator('.jobs-row').getByTitle(otherId, { exact: true });
  await expect(live).toBeVisible();
  await expect(otherLabel).toBeVisible();
  expect(await live.innerText()).not.toBe(await otherLabel.innerText());
  await page.getByRole('button', { name: /Same short suffix/ }).click();
  await expect(page.locator('#bg-job-output')).toContainText('old failed job output');
  await page.getByRole('button', { name: 'Copy job ID', exact: true }).click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe(otherId);
  expect(app.requests.some(r => r.method === 'jobs.read' && r.params.target.job_id === otherId)).toBe(true);
});

test('groups lifecycle states and defaults to an active job even after newer history', async ({ page }) => {
  app = new BackgroundJobsHarness(page);
  const live = app.jobs[0];
  const fixtures = [
    ['completed', { kind: 'exited', code: 0 }],
    ['stopped', { kind: 'stopped', reason: 'user' }],
    ['interrupted', { kind: 'interrupted' }],
    ['limited', { kind: 'stopped', reason: 'time_limit' }],
    ['stopping', { kind: 'stopping' }],
  ];
  for (const [id, state] of fixtures) {
    const view = app.view('runtime-new', id, app.oldPath, state);
    view.job.description = `Lifecycle ${id}`;
    // Even a controllable stopping job must not offer a second stop request.
    view.controllable = state.kind === 'stopping';
    app.jobs.push(view);
  }
  app.jobs.splice(0, 1); app.jobs.splice(1, 0, live);
  await app.install(); await app.goto(); await app.openSession(); await app.openJobs();
  await expect(page.locator('#bg-job-output')).toContainText('ready 你好🙂');
  const active = page.getByRole('group', { name: 'In progress', exact: true });
  const history = page.getByRole('group', { name: 'History', exact: true });
  await expect(active.locator('.jobs-row')).toHaveCount(2);
  await expect(history.locator('.jobs-row')).toHaveCount(5);
  await expect(page.locator('.jobs-history-toggle')).toHaveAttribute('aria-expanded', 'false');
  await expandHistory(page);
  const stop = page.locator('button.jobs-stop');
  const follow = page.locator('.jobs-toolbar button[aria-pressed]');
  for (const [id] of fixtures) {
    const group = id === 'stopping' ? active : history;
    const row = group.getByRole('button', { name: new RegExp(`Lifecycle ${id}`) });
    await row.click();
    await expect(row).toHaveAttribute('aria-pressed', 'true');
    await expect(page.locator('.jobs-detail-title .jobs-status')).toHaveText(await row.locator('.jobs-status').innerText());
    if (id === 'stopping') {
      await expect(stop).toBeDisabled();
      await expect(follow).toBeVisible();
    } else {
      await expect(page.locator('.jobs-output-note')).toHaveText(/\S/);
      await expect(stop).toBeHidden();
      await expect(follow).toBeHidden();
    }
  }
  expect(app.requests.filter(r => r.method === 'jobs.stop')).toHaveLength(0);
});

test('history stays folded by default while active jobs remain visible across refreshes', async ({ page }) => {
  await mount(page);
  const toggle = page.locator('.jobs-history-toggle');
  const active = page.getByRole('group', { name: 'In progress', exact: true });
  const oldJob = page.getByRole('button', { name: /Earlier failing test run/ });
  await expect(toggle).toHaveAttribute('aria-expanded', 'false');
  await expect(active.getByRole('button', { name: /Watch build output/ })).toBeVisible();
  await expect(oldJob).toHaveCount(0);
  await page.locator('.jobs-panel').getByRole('button', { name: 'Refresh', exact: true }).click();
  await expect(toggle).toHaveAttribute('aria-expanded', 'false');
  await toggle.focus(); await page.keyboard.press('Enter');
  await expect(oldJob).toBeVisible();
  const lists = app.requests.filter(r => r.method === 'jobs.list').length;
  await expect.poll(() => app.requests.filter(r => r.method === 'jobs.list').length).toBeGreaterThan(lists);
  await expect(toggle).toHaveAttribute('aria-expanded', 'true');
  await oldJob.click();
  await expect(page.locator('#bg-job-output')).toContainText('old failed job output');
  await toggle.click();
  await expect(oldJob).toHaveCount(0);
  await expect(active.getByRole('button', { name: /Watch build output/ })).toBeVisible();
  await active.getByRole('button', { name: /Watch build output/ }).click();
  // A completing selection remains readable without opening its History group.
  await page.locator('button.jobs-stop').click();
  await expect(page.locator('button.jobs-stop')).toBeHidden();
  await expect(page.locator('#bg-job-output')).toContainText('ready 你好🙂');
  await expect(toggle).toHaveAttribute('aria-expanded', 'false');
});

test('background program calls update live and retain edit diffs after reload', async ({ page }) => {
  app = new BackgroundJobsHarness(page);
  const job = app.jobs[0].job;
  job.data = { ptc_calls: [
    { name: 'edit', arguments: { path: 'note.txt', start_line: 1, old_string: 'before', new_string: 'after' }, status: 'running' },
  ] };
  await app.install(); await app.goto(); await app.openSession(); await app.openJobs();
  const trace = page.locator('.job-program-calls');
  await trace.locator(':scope > summary').click();
  const status = trace.locator('.tool-status[role="img"]');
  await expect(status).toHaveAccessibleName(/\S/);
  const pending = await status.getAttribute('aria-label');
  job.data.ptc_calls[0].status = 'done';
  job.data.ptc_calls[0].result = { content: 'Updated note.txt', is_error: false };
  job.revision++;
  await page.locator('.jobs-panel').getByRole('button', { name: 'Refresh', exact: true }).click();
  await expect(status).not.toHaveAccessibleName(pending);
  await expect(status).toHaveAccessibleName(/\S/);
  const completed = await status.getAttribute('aria-label');
  await page.reload(); await app.openSession(); await app.openJobs();
  await trace.locator(':scope > summary').click();
  const edit = trace.locator('details.tool-call').first();
  await edit.locator(':scope > summary').click();
  await expect(edit).toContainText('before');
  await expect(edit).toContainText('after');
  await expect(status).toHaveAccessibleName(completed);
  job.cleanup_error = 'PTC script exited with unfinished tool calls';
  job.state = { kind: 'exited', code: 0 };
  job.revision++;
  await page.locator('.jobs-panel').getByRole('button', { name: 'Refresh', exact: true }).click();
  await expect(page.getByRole('alert')).toContainText('unfinished tool calls');
  job.cleanup_error = null;
  job.state = { kind: 'interrupted' };
  job.data.ptc_calls[0] = { name: 'edit', arguments: { path: 'note.txt' }, status: 'running' };
  job.revision++;
  await page.reload(); await app.openSession(); await app.openJobs();
  await expandHistory(page);
  await page.getByRole('button', { name: /Watch build output/ }).click();
  await trace.locator(':scope > summary').click();
  await expect(status).toHaveAccessibleName(/\S/);
  await expect(status).not.toHaveAccessibleName(pending);
  await expect(status).not.toHaveAccessibleName(completed);
});
