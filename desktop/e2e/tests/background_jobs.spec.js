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
