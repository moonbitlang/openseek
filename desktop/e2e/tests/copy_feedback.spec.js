import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function openCode(page) {
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture' } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: '```text\ncopy this\n```' } } },
  ];
  await page.addInitScript(() => {
    window.copiedText = [];
    Object.defineProperty(navigator.clipboard, 'writeText', {
      value: text => {
        window.copiedText.push(text);
        return Promise.resolve();
      },
    });
  });
  await app.install();
  await app.goto();
  await app.openSession();
  await page.locator('.chat-code-block').first().hover();
  return page.locator('.chat-code-copy').first();
}

test('copy feedback restarts its timer and restores accessible labels', async ({ page }) => {
  const button = await openCode(page);
  await page.clock.install();
  const label = await button.getAttribute('aria-label');
  await button.click();
  await expect(button).not.toHaveAccessibleName(label);
  await expect(button).toHaveAccessibleName(/\S/);
  const feedback = await button.getAttribute('aria-label');
  await page.clock.runFor(1200);
  await button.click();
  await page.clock.runFor(1200);
  await expect(button).toHaveAccessibleName(feedback);
  await expect(button).toHaveAccessibleName(label);
  expect(await page.evaluate(() => window.copiedText.map(text => text.trim()))).toEqual(['copy this', 'copy this']);
});
