import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function open(page) {
  const app = new DesktopBrowserHarness(page);
  app.searchFiles = ['src/main.mbt'];
  await app.install();
  await app.goto();
  await expect(page.getByRole('button', { name: 'Rabbita browser fixture', exact: true })).toBeVisible();
  return app;
}

test('ultrareview stays a command in the composer and sends the swarm prompt', async ({ page }) => {
  const app = await open(page);
  const task = page.locator('#task');
  await task.fill('/ultrareview');
  await expect(page.locator('.completion-item').filter({ hasText: 'ultrareview' }).first()).toBeVisible();
  await task.press('Enter');
  await expect(task).toHaveValue('/ultrareview ');
  await expect(task).toBeFocused();
  await page.keyboard.type('the parser');
  expect(app.requests.filter(r => r.method === 'agent.start')).toHaveLength(0);
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(r => r.method === 'agent.start')?.params.task).toContain('Focus: the parser');
  const sent = app.requests.find(r => r.method === 'agent.start').params.task;
  expect(sent).toContain('"@builtin/review.mbtx"');
  expect(sent).toContain('"--swarm"');
  // The composer clears as for any sent prompt; the expansion is not left behind.
  await expect(task).toHaveValue('');
});

test('Local native goal and compact commands share input and wait for engine confirmation', async ({ page }) => {
  const app = await open(page);
  await app.openSession();
  await expect(page.locator('.composer-goal')).toContainText('Ship Rabbita 0.15 browser tests');
  const task = page.locator('#task');
  const requests = () => app.requests.filter(r => r.method === 'agent.command');
  await task.fill('/goal');
  await expect(page.locator('.completion-item').filter({hasText: '/goal'})).toBeVisible();
  await task.press('Enter');
  await expect(page.locator('#goal-cancel')).toBeVisible();
  await task.fill('Finish the shared command work');
  await page.locator('#goal-set').click();
  await expect.poll(() => requests().length).toBe(1);
  expect(requests()[0].params.command).toEqual({command: 'goal', action: 'set', text: 'Finish the shared command work'});
  expect(requests()[0].params.session).toBe('session-1');
  await expect(page.locator('.composer-goal.pending')).toContainText('Setting goal');
  const sequence = app.sessionEvents.at(-1).sequence + 1;
  const event = {sequence, item: {kind: 'runtime_notice', payload: {content: '[goal]\nFinish the shared command work'}}};
  app.sessionEvents.push(event);
  app.notify('session.event', {session: 'session-1', session_root: '/workspace/.openseek', sequence, event});
  await expect(page.locator('.composer-goal.pending')).toHaveCount(0);
  await expect(page.locator('.composer-goal')).toContainText('Goal: Finish the shared command work');
  await task.fill('/compact');
  await expect(page.locator('.completion-item').filter({hasText: '/compact'})).toBeVisible();
  await task.press('Enter');
  await expect.poll(() => requests().length).toBe(2);
  expect(requests()[1].params.command).toEqual({command: 'compact'});
  await expect(page.locator('.composer-notice-text')).toContainText('Compacting context');
  app.notify('agent.event', {session: 'session-1', event: {event: 'compaction_started', from_sequence: 1, to_sequence: sequence}});
  app.notify('agent.event', {session: 'session-1', event: {event: 'compaction_finished', from_sequence: 1, to_sequence: sequence, summary: 'Shared command work'}});
  await expect(page.locator('.composer-notice-text')).toHaveCount(0);
  await task.fill('Keep this draft');
});
