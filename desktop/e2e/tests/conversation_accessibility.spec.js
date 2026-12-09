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
  await page.getByRole('button', { name: 'Hide sidebar', exact: true }).focus();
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
  const actions = first.getByRole('button', { name: 'Conversation actions' });
  await expect(first).toHaveAttribute('data-slot', 'context-menu-trigger');
  await expect(actions).toBeFocused();
  // The load spinner leaving the row must not take the focused trigger with it.
  const loading = first.getByRole('status', { name: 'Loading messages' });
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
  const menu = page.getByRole('menu', { name: 'Conversation actions' });
  await menu.getByRole('menuitem', { name: 'Archive', exact: true }).click();
  // Archived conversations leave the sidebar for Settings' archived page.
  await expect(first).toHaveCount(0);
  await expect(openSecond).toHaveAttribute('aria-current', 'true');
  expect(app.requests.filter(r => r.method === 'session.archive')).toHaveLength(1);
  expect(app.requests.filter(r => r.method === 'session.load' && r.params?.session === 'session-1')).toHaveLength(1);
});

test('opening another conversation saves an edited title, and a failed rename reports even after folding', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.liveSessions.push({ id: 'session-2', title: 'Second conversation', updated_at_ms: 2 });
  await app.install();
  await app.goto();
  const first = page.locator('.conversation-row[title="session-1"]');
  const second = page.locator('.conversation-row[title="session-2"]');
  await first.hover();
  await first.getByRole('button', { name: 'Conversation actions' }).click({ button: 'right' });
  await expect(page.getByRole('menu', { name: 'Conversation actions' }))
    .toHaveAttribute('data-slot', 'context-menu-content');
  await page.getByRole('menuitem', { name: 'Rename…' }).click();
  const input = first.getByRole('textbox', { name: 'Rename conversation' });
  await expect(input).toBeFocused();
  await input.fill('Saved by opening another');
  // A title's pointer press keeps focus where it was, so the field never sees
  // focus leave; opening the other conversation still commits the edit.
  await second.getByRole('button', { name: 'Second conversation', exact: true }).click();
  await expect(second.getByRole('button', { name: 'Second conversation', exact: true })).toHaveAttribute('aria-current', 'true');
  await expect(input).toHaveCount(0);
  await expect(
    first.getByRole('button', { name: 'Saved by opening another', exact: true }),
  ).toBeVisible();
  expect(app.requests.filter(r => r.method === 'session.rename').map(r => r.params.title))
    .toEqual(['Saved by opening another']);
  // The renamed row is left at rest: focus was not handed back to it, so its
  // actions are not pinned open.
  await page.mouse.move(1439, 899);
  await expect(first.locator('.row-menu-button')).toBeHidden();

  // A failed rename is reported even after its project is folded.
  await first.hover();
  await first.locator('.row-menu-button').click();
  await page.getByRole('menuitem', { name: 'Rename…' }).click();
  await expect(input).toBeFocused();
  await input.fill('Will not save');
  app.rpcErrors.set('session.rename', 'fixture rename unavailable');
  app.rpcDelays.set('session.rename', 400);
  const disclosure = page.getByRole('button', { name: 'workspace', exact: true });
  await disclosure.click();
  await expect(disclosure).toHaveAttribute('aria-expanded', 'false');
  await expect(page.locator('.notification')).toContainText(
    'Rename failed: fixture rename unavailable',
  );
  await disclosure.click();
  await expect(first.getByRole('button', { name: 'Saved by opening another', exact: true })).toBeVisible();
  await expect(input).toHaveCount(0);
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
  const input = row.getByRole('textbox', { name: 'Rename conversation' });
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

test('a project keeps its expanded preview when folded and reopened', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.liveSessions = Array.from({ length: 12 }, (_, i) => ({
    id: `session-${i + 1}`, title: `Conversation ${i + 1}`, updated_at_ms: 12 - i,
  }));
  await app.install();
  await app.goto();
  const project = page.locator('.sidebar-project').first();
  const disclosure = project.locator('.workspace-disclosure');
  const rows = project.locator('.conversation-row');
  await project.getByRole('button', { name: 'Show more', exact: true }).click();
  await expect(rows).toHaveCount(12);
  await disclosure.click();
  await expect(disclosure).toHaveAttribute('aria-expanded', 'false');
  await disclosure.click();
  await expect(rows).toHaveCount(12);
  await expect(project.getByRole('button', { name: 'Conversation 12', exact: true })).toBeVisible();
});
