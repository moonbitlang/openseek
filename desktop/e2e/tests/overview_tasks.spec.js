import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const command = 'npm run dev -- --host 127.0.0.1 --port 5173 --strictPort --open false';

function job(id, { command, state, startedAgoMs = 65000, subagent = null }) {
  const now = Date.now();
  return {
    job: {
      schema_version: 1, generation: 'runtime', id, revision: 1, command,
      description: null, cwd: '/workspace', state,
      started_at_ms: now - startedAgoMs, backgrounded_at_ms: now - startedAgoMs,
      finished_at_ms: state.kind === 'running' ? null : now - 1000,
      last_output_at_ms: null, output_file: null, output_persistent: false,
      output_bytes: 0, output_chars: 0, output_truncated: false, invalid_utf8: false,
      output_error: null, persistence_error: null, cleanup_error: null,
      ...(subagent ? { subagent } : {}),
    },
    output_path: null,
    controllable: state.kind === 'running',
    error: null,
  };
}

const running = { kind: 'running' };

function lists(app) {
  return app.requests.filter(request => request.method === 'jobs.list').length;
}

test('the overview lists what the conversation runs in the background', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.jobs = [
    job('bg-3', { command, state: running }),
    job('bg-2', { command: 'subagent', state: running, subagent: {
      kind: 'explore', label: 'map the jobs package', session: 'session-1-sr-1',
      launch: { kind: 'direct' }, workspace: { kind: 'in_place' },
    } }),
    job('bg-1', { command: 'just test', state: { kind: 'exited', code: 0 } }),
  ];
  await page.clock.install();
  await app.install();
  await app.goto();
  await app.openSession();
  // Nothing on screen reads the jobs yet.
  expect(lists(app)).toBe(0);

  const toggle = page.locator('button.conv-overview-toggle');
  await toggle.click();
  const panel = page.locator('aside.conv-overview');
  const card = panel.locator('.conv-overview-card').filter({ has: page.getByRole('button', { name: 'Background tasks', exact: true }) });
  const title = card.locator('button[aria-expanded]');
  await expect(title).toHaveAttribute('aria-expanded', 'false');
  await title.click();
  await expect(title).toHaveAttribute('aria-expanded', 'true');
  await expect(panel.getByTitle(command, { exact: true })).toBeVisible();
  await expect(panel).toContainText('map the jobs package');
  // The summary lists the jobs; reading their output is the Jobs panel's.
  expect(app.requests.some(request => request.method === 'jobs.read')).toBe(false);
  const scope = app.requests.find(request => request.method === 'jobs.list').params.scope;
  expect(scope).toMatchObject({ session: 'session-1', workspace: '/workspace', archived: false });

  // The overview keeps the card current at its own, slower pace.
  const shown = lists(app);
  await expect.poll(() => lists(app), { timeout: 5000 }).toBeGreaterThan(shown);

  // Hidden, it asks nothing.
  await toggle.click();
  await expect(panel).toBeHidden();
  const hidden = lists(app);
  await page.clock.runFor(5000);
  expect(lists(app)).toBe(hidden);

  // The card's button opens the Jobs panel, which lists every job, and hides
  // it again like the titlebar's panel toggles.
  await toggle.click();
  const open = card.locator('button[aria-pressed]');
  await expect(open).toHaveAttribute('aria-pressed', 'false');
  await open.click();
  await expect(page.locator('.jobs-panel')).toBeVisible();
  await expect(page.locator('.jobs-panel')).toContainText('just test');
  await expect(open).toHaveAttribute('aria-pressed', 'true');
  await open.click();
  await expect(page.locator('.jobs-panel')).toBeHidden();
  await expect(open).toBeVisible();

  // Once nothing runs, the card goes away.
  for (const view of app.jobs) {
    view.job.state = { kind: 'exited', code: 0 };
    view.job.finished_at_ms = Date.now();
    view.job.revision += 1;
    view.controllable = false;
  }
  await expect(title).toBeHidden();
});
