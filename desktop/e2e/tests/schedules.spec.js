import { test, expect } from './support/test.js';
import { selectAccountMenuItem } from './support/account_menu.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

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
  await page.locator('#schedule-workspace').selectOption('/workspace');
  await page.locator('#schedule-task').fill('Check the repository and summarize findings.');
  await page.locator('#schedule-timing').selectOption('once');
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
  await page.getByRole('button', { name: 'Stop run', exact: true }).first().click();
  await expect(page.getByRole('button', { name: 'Open session', exact: true })).toBeVisible();
  await page.getByRole('button', { name: 'Open session', exact: true }).click();
  await expect.poll(() => app.requests.some(r => r.method === 'session.load')).toBe(true);
});

