import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('browser transcript opens a new tab on left, Ctrl/Cmd, and middle click', async ({ page, context }) => {
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture link' } } },
    { sequence: 2, item: { kind: 'assistant', payload: {
      content: '[External docs](https://example.test/docs)',
    } } },
  ];
  await context.route('https://example.test/docs', route => route.fulfill({
    contentType: 'text/html', body: '<title>External docs</title>',
  }));
  await app.install();
  await app.goto();
  await app.openSession();
  const originalURL = page.url();
  const link = page.locator('.transcript').getByRole('link', { name: 'External docs' });
  for (const options of [{}, { modifiers: ['ControlOrMeta'] }, { button: 'middle' }]) {
    const popupPromise = context.waitForEvent('page', { timeout: 5000 });
    await link.click(options);
    const popup = await popupPromise;
    await expect(popup).toHaveURL('https://example.test/docs');
    expect(page.url()).toBe(originalURL);
    await popup.close();
  }
  expect(app.requests.filter(request =>
    request.method === 'shell.open_external' || request.method === 'browser.open')).toEqual([]);
});

test('transcript links open RUI context menus that survive streaming updates and distinguish citation card links', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture context menus' } } },
  ];
  await app.install();
  await app.goto();
  await app.openSession();

  const run = { run_id: 'link-menu-run', session: 'session-1' };
  app.notify('agent.started', {
    ...run, session_root: '/workspace/.openseek', model: 'deepseek-v4-pro', max_steps: 1000,
  });
  const live = page.locator('#transcript .msg.streaming');
  const initial = 'See [Primary docs](https://example.test/primary).';
  app.notify('agent.event', { ...run, event: { event: 'assistant_delta', content: initial } });
  const link = live.getByRole('link', { name: 'Primary docs', exact: true });
  await expect(link).toBeVisible();

  await link.click({ button: 'right' });
  const menu = page.locator('[data-slot="context-menu-content"][data-state="open"]');
  await expect(menu).toBeVisible();

  // Streaming more text and a citation block must keep the open link menu visible.
  const addition = [
    ' More details follow.[^1]',
    '',
    '[^1]: [Main source](https://example.test/main-source) — also see [Secondary ref](https://example.test/secondary-ref).',
  ].join('\n');
  app.notify('agent.event', { ...run, event: { event: 'assistant_delta', content: addition } });
  await expect(live).toContainText('More details follow.');
  await expect(menu).toBeVisible();

  await menu.getByRole('menuitem', { name: 'Copy Link', exact: true }).click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe('https://example.test/primary');

  // Citation source card: card title area opens main source menu; secondary link opens its own menu.
  const sources = live.getByRole('group', { name: 'Sources', exact: true });
  await sources.locator('summary').click();
  const secondary = sources.getByRole('link', { name: 'Secondary ref', exact: true });
  await secondary.click({ button: 'right' });
  await expect(menu).toBeVisible();
  await menu.getByRole('menuitem', { name: 'Copy Link', exact: true }).click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe('https://example.test/secondary-ref');

  const badgeBox = await sources.locator('.citation-source-number').boundingBox();
  expect(badgeBox).not.toBeNull();
  await page.mouse.click(badgeBox.x + badgeBox.width / 2, badgeBox.y + badgeBox.height / 2, { button: 'right' });
  await expect(menu).toBeVisible();
  await menu.getByRole('menuitem', { name: 'Copy Link', exact: true }).click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe('https://example.test/main-source');
});
