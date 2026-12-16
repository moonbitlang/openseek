import { test, expect } from './support/test.js';
import { selectAccountMenuItem } from './support/account_menu.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { CloudHarness, authOrigin, cloudOrigin, sessionA, sessionB } from './support/cloud_harness.js';

class ScheduleHarness extends DesktopBrowserHarness {
  constructor(page) {
    super(page);
    this.schedules = { entries: [], runs: [] };
    // Action name -> refusal reason the host answers it with.
    this.refusals = new Map();
  }
  replyFor(request) {
    if (request.method === 'schedules.list') return structuredClone(this.schedules);
    if (request.method === 'schedules.save') {
      const { id, spec, run_now } = request.params;
      const previous = this.schedules.entries.find(e => e.id === id);
      const state = previous?.state ?? { kind: 'active', next_at: spec.timing.at ?? Date.now() + 60000 };
      const entry = { id: id || 'plan-1', spec, state, run_requested: run_now || !!previous?.run_requested };
      this.schedules.entries = [...this.schedules.entries.filter(e => e.id !== entry.id), entry];
      return { status: 'changed', state: structuredClone(this.schedules) };
    }
    if (request.method === 'schedules.action') {
      const refusal = this.refusals.get(request.params.action);
      if (refusal) return { status: 'refused', reason: refusal };
      const entry = this.schedules.entries.find(e => e.id === request.params.id);
      switch (request.params.action) {
        case 'pause': entry.state = { kind: 'paused', reason: 'manual' }; entry.run_requested = false; break;
        case 'resume': entry.state = { kind: 'active', next_at: entry.spec.timing.at ?? Date.now() + 60000 }; break;
        case 'delete': this.schedules.entries = []; break;
        case 'run': this.schedules.runs.push({
          id: 'run-1', schedule_id: entry.id, name: entry.spec.name, workspace: '/workspace',
          session: 'session-1', started_at: Date.now(), status: { kind: 'running' }, log_path: '/runtime/run-1.log',
        }); break;
        case 'stop': this.schedules.runs[0].status = { kind: 'stopped' }; this.schedules.runs[0].finished_at = Date.now(); break;
      }
      return { status: 'changed', state: structuredClone(this.schedules) };
    }
    return super.replyFor(request);
  }
}

test('schedule form, running controls, and completed session navigation', async ({ page }) => {
  const app = new ScheduleHarness(page);
  await app.install();
  await app.goto();
  await selectAccountMenuItem(page, 'Scheduled');
  await expect(page.getByRole('heading', { name: 'Scheduled tasks' })).toBeVisible();
  await page.getByRole('button', { name: 'New schedule', exact: true }).click();
  await page.getByLabel('Name', { exact: true }).fill('Inspect project');
  await page.getByLabel('Working directory', { exact: true }).selectOption('/workspace');
  await page.getByLabel('Task', { exact: true }).fill('Check the repository and summarize findings.');
  await page.getByLabel('Schedule', { exact: true }).selectOption('once');
  await page.getByLabel('Minutes', { exact: true }).fill('10');
  await page.getByRole('button', { name: 'Save schedule', exact: true }).click();
  await expect(page.locator('.schedule-form')).toHaveCount(0);
  await expect(page.getByRole('heading', { name: 'Inspect project', exact: true })).toBeVisible();
  expect(app.requests.find(r => r.method === 'schedules.save').params.spec.timing.kind).toBe('once');
  await page.getByRole('button', { name: 'Pause', exact: true }).click();
  await expect(page.getByRole('button', { name: 'Resume', exact: true })).toBeVisible();
  await page.getByRole('button', { name: 'Run now', exact: true }).click();
  await expect(page.getByRole('button', { name: 'Run now', exact: true })).toBeDisabled();
  await expect(page.getByRole('button', { name: 'Open session', exact: true })).toBeVisible();
  await page.getByRole('button', { name: 'Open session', exact: true }).click();
  await expect.poll(() => app.requests.some(r => r.method === 'session.load')).toBe(true);
  await selectAccountMenuItem(page, 'Scheduled');
  await page.getByRole('button', { name: 'Stop run', exact: true }).first().click();
  await expect(page.getByRole('button', { name: 'Open session', exact: true })).toBeVisible();
  await page.getByRole('button', { name: 'Open session', exact: true }).click();
  await expect.poll(() => app.requests.some(r => r.method === 'session.load')).toBe(true);
});

test('automatic directory and save-and-run-now work without choosing a project', async ({ page }) => {
  const app = new ScheduleHarness(page);
  await app.install();
  await app.goto();
  await selectAccountMenuItem(page, 'Scheduled');
  await page.getByRole('button', { name: 'New schedule', exact: true }).click();
  await expect(page.getByLabel('Working directory', { exact: true })).toHaveValue('auto');
  await page.getByLabel('Name', { exact: true }).fill('Community updates');
  await page.getByLabel('Task', { exact: true }).fill('Summarize new community posts.');
  await page.getByRole('button', { name: 'Save and run now', exact: true }).click();
  await expect(page.locator('.schedule-form')).toHaveCount(0);
  const payload = app.requests.find(r => r.method === 'schedules.save').params;
  expect(payload.run_now).toBe(true);
  expect(payload.spec).not.toHaveProperty('workspace');
  expect(payload.spec.timing).toEqual({ kind: 'every', minutes: 30 });
  await expect(page.getByText('Every 30 min · Queued', { exact: true })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Run now', exact: true })).toBeDisabled();
  await page.getByRole('button', { name: 'Edit', exact: true }).click();
  await expect(page.getByLabel('Working directory', { exact: true })).toHaveValue('auto');
});

test('new automatic folder resolves placement and tails without refresh', async ({ page }) => {
  const app = new ScheduleHarness(page);
  await app.install();
  await app.goto();
  await selectAccountMenuItem(page, 'Scheduled');
  await expect(page.getByText('No schedules yet.', { exact: false })).toBeVisible();
  const workspace = '/Users/test/OpenSeek/Scheduled/new-task';
  app.workspaces.push(workspace);
  app.sessionGroups = (sessions) => ({ groups: [{ workspace, name: 'Automatic task', session_root: workspace + '/.openseek', sessions: sessions === app.archivedSessions ? [] : [{ id: 'session-1', title: 'Community watch', updated_at_ms: Date.now() }], error: '' }] });
  app.schedules.runs.push({ id: 'live-run', schedule_id: 'live-plan', name: 'Community watch', workspace, session: 'session-1', started_at: Date.now(), status: { kind: 'running' }, log_path: '/run.log' });
  app.notify('session.changed', { change: 'created', session: 'session-1', workspace });
  await expect(page.getByRole('button', { name: 'Open session', exact: true })).toBeVisible();
  await page.getByRole('button', { name: 'Open session', exact: true }).click();
  await expect.poll(() => app.requests.some(r => r.method === 'worktree.list' && r.params.workspace === workspace)).toBe(true);
  await expect(page.getByText('Waiting for workspace placement…', { exact: true })).toHaveCount(0);
  await expect(page.locator('#transcript')).toBeVisible();
  await expect(page.locator('#transcript')).toContainText('Browser result');
  await expect(page.getByText('Scheduled task · Read only while running', { exact: true })).toBeVisible();
  await expect(page.locator('textarea#task')).toHaveCount(0);
  const submissionsBefore = app.requests.filter(r => ['agent.start', 'agent.command'].includes(r.method)).length;
  await page.locator('#transcript').click();
  await page.keyboard.press('Enter');
  await page.keyboard.press('Control+Enter');
  expect(app.requests.filter(r => ['agent.start', 'agent.command'].includes(r.method)).length).toBe(submissionsBefore);
  const readsBefore = app.requests.filter(r => r.method === 'session.load').length;
  let sequence = Math.max(...app.sessionEvents.map(e => e.sequence));
  for (const content of ['Automatic live update one', 'Automatic live update two']) {
    sequence += 1;
    app.notify('session.event', { session: 'session-1', session_root: workspace + '/.openseek', sequence, event: { sequence, item: { kind: 'assistant', payload: { content } } } });
    await expect(page.locator('#transcript')).toContainText(content);
  }
  expect(app.requests.filter(r => r.method === 'session.load').length).toBe(readsBefore);
  app.schedules.runs[0].status = { kind: 'succeeded' };
  app.schedules.runs[0].finished_at = Date.now();
  app.notify('session.changed', { change: 'created', session: 'session-1', workspace });
  await expect(page.locator('textarea#task')).toBeVisible();
  await expect(page.getByText('Scheduled task · Read only while running', { exact: true })).toHaveCount(0);
  app.schedules.runs[0].status = { kind: 'running' };
  await selectAccountMenuItem(page, 'Scheduled');
  await expect(page.getByRole('region', { name: 'Running', exact: true }).getByRole('button', { name: 'Open session' })).toBeVisible();
  app.schedules.runs[0].status = { kind: 'succeeded' };
  app.schedules.runs[0].finished_at = Date.now();
  app.notify('session.changed', { change: 'created', session: 'session-1', workspace });
  await expect(page.getByRole('region', { name: 'Running', exact: true }).getByRole('button', { name: 'Open session' })).toHaveCount(0);
  await expect(page.getByRole('region', { name: 'Run history', exact: true })).toContainText('Completed');
});

test('editing a credit-paused schedule leaves it paused until Resume', async ({ page }) => {
  const app = new ScheduleHarness(page);
  app.schedules.entries = [{
    id: 'plan-1',
    spec: { name: 'Hourly check', task: 'Inspect', timing: { kind: 'every', minutes: 60 }, timeout_minutes: 10 },
    state: { kind: 'paused', reason: 'insufficient_credits' }, run_requested: false,
  }];
  await app.install();
  await app.goto();
  await selectAccountMenuItem(page, 'Scheduled');
  const paused = page.getByText('Paused · Insufficient credits', { exact: true });
  await expect(paused).toBeVisible();
  await page.getByRole('button', { name: 'Edit', exact: true }).click();
  await page.getByLabel('Name', { exact: true }).fill('Renamed');
  await page.getByRole('button', { name: 'Save schedule', exact: true }).click();
  await expect(page.getByRole('heading', { name: 'Renamed', exact: true })).toBeVisible();
  await expect(paused).toBeVisible();
  await page.getByRole('button', { name: 'Resume', exact: true }).click();
  await expect(page.getByRole('button', { name: 'Pause', exact: true })).toBeVisible();
  await expect(paused).toHaveCount(0);
});

test('old setup failures without logs, skip reasons, and declined actions stay readable', async ({ page }) => {
  const app = new ScheduleHarness(page);
  app.schedules.entries = [{
    id: 'plan-1',
    spec: { name: 'Hourly check', task: 'Check', timing: { kind: 'every', minutes: 60 }, timeout_minutes: 30 },
    state: { kind: 'active', next_at: Date.now() + 60000 }, run_requested: false, skipped: 'capacity_full',
  }];
  app.schedules.runs.push({
    id: 'old-run', schedule_id: 'old-plan', name: 'Community', workspace: '/workspace', session: 'old-session',
    started_at: Date.now(), finished_at: Date.now(),
    status: { kind: 'failed', message: 'Could not prepare working directory' }, log_path: '/missing.log',
  });
  app.rpcErrors.set('fs.read_file', 'No such file');
  app.refusals.set('run', 'already_queued');
  await app.install();
  await app.goto();
  await selectAccountMenuItem(page, 'Scheduled');
  await page.getByRole('button', { name: 'View log', exact: true }).click();
  await expect(page.locator('.schedule-log-content')).toContainText('Could not prepare working directory');
  await expect(page.getByRole('alert')).toHaveCount(0);
  await expect(page.getByText('Skipped: all execution slots were busy', { exact: true })).toBeVisible();
  await page.getByRole('button', { name: 'Run now', exact: true }).click();
  await expect(page.getByRole('alert')).toHaveText('This schedule is already queued to run');
  // A declined action leaves the controls usable.
  await expect(page.getByRole('button', { name: 'Run now', exact: true })).toBeEnabled();
});

test('Cloud schedules require consent, keep local paths private and open the cloud run', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.sessionIds = [sessionA];
  await cloud.install();
  const state = {entries: [], runs: []};
  let rejection = 503;
  const calls = [];
  await page.route(cloudOrigin + '/v1/schedules**', respond);
  async function respond(route) {
    const request = route.request();
    const headers = { 'Access-Control-Allow-Origin': authOrigin, 'Access-Control-Allow-Headers': 'Authorization, Content-Type', 'Access-Control-Allow-Methods': 'GET, POST, OPTIONS' };
    if (request.method() === 'OPTIONS') return route.fulfill({ status: 204, headers });
    expect(request.headers().authorization).toBe('Bearer ts_fixture-123');
    if (request.method() === 'GET') return route.fulfill({ headers, json: state });
    const payload = request.postDataJSON();
    calls.push(payload);
    if (rejection) return route.fulfill({ status: rejection, headers, body: '' });
    if (request.url().endsWith('/save')) {
      state.entries = [{ id: 'plan', spec: payload.spec, state: {kind: 'active', next_at: Date.now() + 60000}, run_requested: false }];
    } else {
      state.entries[0].state = {kind: 'paused', reason: 'insufficient_credits'};
      cloud.sessionIds.unshift(sessionB);
      state.runs = [{id: 'run', schedule_id: 'plan', name: 'Cloud task', workspace: sessionB, session: sessionB, started_at: 1000, finished_at: 2000, status: {kind: 'failed', message: 'Insufficient credits'}}];
    }
    return route.fulfill({ headers, json: {status: 'changed', state} });
  }
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await selectAccountMenuItem(page, 'Scheduled');
  await page.getByRole('button', { name: 'New schedule', exact: true }).click();
  const directory = page.getByLabel('Working directory', { exact: true });
  await expect(directory).toHaveCount(0);
  await page.getByLabel('Name', { exact: true }).fill('Cloud task');
  await page.getByLabel('Task', { exact: true }).fill('Inspect');
  const save = page.getByRole('button', { name: 'Save schedule', exact: true });
  await save.click();
  await expect(page.getByText('Background model access is unavailable.', { exact: true }).first()).toBeVisible();
  rejection = 403;
  await save.click();
  await expect(page.getByText(/Enable background model access/).first()).toBeVisible();
  rejection = null;
  await save.click();
  await page.getByRole('button', { name: 'Edit', exact: true }).click();
  await expect(page.getByLabel('Name', { exact: true })).toHaveValue('Cloud task');
  await expect(directory).toHaveCount(0);
  await save.click();
  await page.getByRole('button', { name: 'Run now', exact: true }).click();
  await expect(page.getByText('Paused · Insufficient credits', {exact: true})).toBeVisible();
  for (const call of calls.filter(call => call.spec)) {
    expect(call.spec).not.toHaveProperty('workspace');
  }
  expect(calls.at(-2).id).toBe('plan');
  expect(calls.at(-1)).toEqual({id: 'plan', action: 'run'});
  await page.getByRole('button', { name: 'Open session', exact: true }).click();
  await expect(page).toHaveURL(authOrigin + '/cloud/session/' + sessionB);
  await expect(page.getByRole('main').getByText(cloud.titles.get(sessionB), { exact: true })).toBeVisible();
  await expect(page.locator('#task')).toBeEditable();
});

test('a direct link to a scheduled session stays read-only until the reservation ends', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.sessionSettings.set(sessionA, { scheduled: true });
  await cloud.install();
  await page.goto(authOrigin + '/cloud/session/' + sessionA);
  await expect(page.getByText('Scheduled task · Read only while running', { exact: true })).toBeVisible();
  await expect(page.getByRole('button', { name: 'View task', exact: true })).toBeVisible();
  cloud.sessionSettings.delete(sessionA);
  await expect(page.locator('#task')).toBeEditable();
});
