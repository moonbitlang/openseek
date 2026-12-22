import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('conversation titles support keyboard activation and independent row actions', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.liveSessions.push({ id: 'session-2', title: 'Second conversation', updated_at_ms: 2 });
  await app.install();
  await app.goto();
  const first = page.locator('.conversation-row[title="session-1"]');
  const second = page.locator('.conversation-row[title="session-2"]');
  const openFirst = first.getByRole('button', { name: 'Rabbita browser fixture', exact: true });
  const openSecond = second.getByRole('button', { name: 'Second conversation', exact: true });
  await expect(openFirst).toBeVisible();
  // Reach the title using actual Tab navigation rather than focusing it directly.
  await page.locator('button.sidebar-toggle').focus();
  for (let i = 0; i < 30 && !(await openFirst.evaluate(el => el === document.activeElement)); i++) {
    await page.keyboard.press('Tab');
  }
  await expect(openFirst).toBeFocused();
  app.rpcDelays.set('session.load', 600);
  await page.keyboard.press('Enter');
  await expect(openFirst).toHaveAttribute('aria-current', 'true');
  await expect.poll(() => app.requests.filter(r => r.method === 'session.load' && r.params?.session === 'session-1').length).toBe(1);
  await page.keyboard.press('Tab');
  // A live row's actions sit behind one overflow trigger.
  const actions = first.locator('button[aria-haspopup="menu"]');
  await expect(actions).toBeFocused();
  // Finishing the load must not take the focused trigger with it.
  const loading = first.getByRole('status');
  await expect(loading).toBeVisible();
  await expect(loading).toBeHidden();
  app.rpcDelays.delete('session.load');
  await expect(actions).toBeFocused();
  await expect(actions).toBeVisible();
  await openSecond.focus();
  await page.keyboard.press('Space');
  await expect(openSecond).toHaveAttribute('aria-current', 'true');
  await expect(openFirst).toHaveAttribute('aria-current', 'false');
  await expect.poll(() => app.requests.filter(r => r.method === 'session.load' && r.params?.session === 'session-2').length).toBe(1);
  expect(app.requests.filter(r => r.method === 'session.archive' || r.method === 'session.unarchive')).toEqual([]);
  await openFirst.focus();
  await page.keyboard.press('Tab');
  await expect(actions).toBeFocused();
  await page.keyboard.press('Enter');
  const menu = page.getByRole('menu');
  await menu.getByRole('menuitem', { name: 'Archive', exact: true }).click();
  // Archived conversations leave the sidebar for Settings' archived page.
  await expect(first).toHaveCount(0);
  await expect(openSecond).toHaveAttribute('aria-current', 'true');
  expect(app.requests.filter(r => r.method === 'session.archive')).toHaveLength(1);
  expect(app.requests.filter(r => r.method === 'session.load' && r.params?.session === 'session-1')).toHaveLength(1);
});

test('a background reorder does not end or save a title being edited', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.liveSessions[0].updated_at_ms = 5;
  app.liveSessions.push({ id: 'session-2', title: 'Second conversation', updated_at_ms: 6 });
  app.liveSessions.push({ id: 'session-3', title: 'Third conversation', updated_at_ms: 7 });
  await app.install();
  await app.goto();
  const order = () => page.locator('.conversation-row').evaluateAll(
    rows => rows.map(row => row.getAttribute('title')));
  await expect.poll(order).toEqual(['session-3', 'session-2', 'session-1']);
  const row = page.locator('.conversation-row[title="session-3"]');
  await row.hover();
  await row.locator('.row-menu-button').click();
  await page.getByRole('menuitem', { name: 'Rename…' }).click();
  const input = row.getByRole('textbox');
  await expect(input).toBeFocused();
  await input.pressSequentially('Half');
  // The edited row drops to the end: the list re-inserts its node, which
  // blurs the field without the user leaving it.
  app.liveSessions.find(session => session.id === 'session-3').updated_at_ms = 1;
  app.notify('session.changed', { change: 'created', session: 'session-3', workspace: '/workspace' });
  await expect.poll(order).toEqual(['session-2', 'session-1', 'session-3']);
  await expect(input).toBeFocused();
  await input.pressSequentially(' typed');
  await expect(input).toHaveValue('Half typed');
  expect(app.requests.filter(r => r.method === 'session.rename')).toEqual([]);
  await input.press('Enter');
  await expect.poll(() => app.requests.filter(r => r.method === 'session.rename')
    .map(r => r.params.title)).toEqual(['Half typed']);
});
