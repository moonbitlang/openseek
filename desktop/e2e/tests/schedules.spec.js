import { test, expect } from './support/test.js';
import { selectAccountMenuItem } from './support/account_menu.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';
import { CloudHarness, authOrigin, cloudOrigin, sessionA, sessionB } from './support/cloud_harness.js';

class ScheduleHarness extends DesktopBrowserHarness {
  constructor(page) {
    super(page);
    this.schedules = { entries: [], runs: [] };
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
      const entry = this.schedules.entries.find(e => e.id === request.params.id);
      switch (request.params.action) {
        case 'pause': entry.state = { kind: 'paused', reason: 'manual' }; entry.run_requested = false; break;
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
  await expect(page.locator('.schedules-page')).toBeVisible();
  await page.getByRole('button', { name: 'New schedule', exact: true }).click();
  await page.locator('#schedule-name').fill('Inspect project');
  await page.locator('#schedule-workspace').click();
  await page.locator('[role="option"][data-value="/workspace"]').click();
  await page.locator('#schedule-task').fill('Check the repository and summarize findings.');
  await page.locator('#schedule-timing').click();
  await page.locator('[role="option"][data-value="once"]').click();
  await page.locator('#schedule-minutes').fill('10');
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
  const stop = page.getByRole('button', { name: 'Stop run', exact: true });
  await stop.first().click();
  await expect(stop).toHaveCount(0);
  await page.getByRole('button', { name: 'Open session', exact: true }).click();
  await expect(page.locator('#schedules-dialog')).toBeHidden();
  await expect(page.locator('#task')).toBeEditable();
});

test('switching schedule location routes requests independently of the open conversation', async ({ page }) => {
  const cloud = new CloudHarness(page, { desktop: true });
  cloud.meStatus = 200;
  cloud.device = new ScheduleHarness(page);
  await cloud.install();
  await cloud.goto();
  await cloud.row(sessionA).click();
  await selectAccountMenuItem(page, 'Scheduled');
  const cloudLists = () => cloud.requests.filter(r => r.path === '/v1/schedules').length;
  await expect.poll(cloudLists).toBeGreaterThan(0);
  const switchLocation = async () => {
    await page.locator('#schedules-source-trigger').click();
    await page.getByRole('option', { selected: false }).click();
  };
  await switchLocation();
  await expect.poll(() => cloud.hostRequests.some(r => r.method === 'schedules.list')).toBe(true);
  await page.getByRole('button', { name: 'New schedule', exact: true }).click();
  await page.locator('#schedule-name').fill('Device task');
  await page.locator('#schedule-task').fill('Inspect');
  await page.getByRole('button', { name: 'Save schedule', exact: true }).click();
  const task = page.getByRole('heading', { name: 'Device task', exact: true });
  await expect(task).toBeVisible();
  expect(cloud.device.schedules.entries[0]?.spec.name).toBe('Device task');
  const before = cloudLists();
  await switchLocation();
  await expect.poll(cloudLists).toBeGreaterThan(before);
  await expect(task).toHaveCount(0);
});

test('Cloud schedules save directly, keep local paths private and open the cloud run', async ({ page }) => {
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
  await expect(page.getByText('Cloud scheduling is temporarily unavailable.', { exact: true }).first()).toBeVisible();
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
