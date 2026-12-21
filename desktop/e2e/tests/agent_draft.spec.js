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
  const goal = page.locator('.composer-goal');
  await expect(goal).toContainText('Finish the shared command work');
  const pending = await goal.innerText();
  const sequence = app.sessionEvents.at(-1).sequence + 1;
  const event = {sequence, item: {kind: 'runtime_notice', payload: {content: '[goal]\nFinish the shared command work'}}};
  app.sessionEvents.push(event);
  app.notify('session.event', {session: 'session-1', session_root: '/workspace/.openseek', sequence, event});
  await expect.poll(() => goal.innerText()).not.toBe(pending);
  await expect(goal).toContainText('Finish the shared command work');
  await task.fill('/compact');
  await expect(page.locator('.completion-item').filter({hasText: '/compact'})).toBeVisible();
  await task.press('Enter');
  await expect.poll(() => requests().length).toBe(2);
  expect(requests()[1].params.command).toEqual({command: 'compact'});
  await expect(page.locator('.composer-notice-text')).toBeVisible();
  app.notify('agent.event', {session: 'session-1', event: {event: 'compaction_started', from_sequence: 1, to_sequence: sequence}});
  app.notify('agent.event', {session: 'session-1', event: {event: 'compaction_finished', from_sequence: 1, to_sequence: sequence, summary: 'Shared command work'}});
  await expect(page.locator('.composer-notice-text')).toHaveCount(0);
  await task.fill('Keep this draft');
});
