import { test, expect } from './support/test.js';
import { readFileSync } from 'node:fs';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

const bytes = readFileSync(new URL('../../../deepseek/client/testdata/two-colors.png', import.meta.url));
const png = bytes.toString('base64');
const url = `data:image/png;base64,${png}`;
const image = { name: 'two-colors.png', mimeType: 'image/png', buffer: bytes };

async function open(page) {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await app.openSession();
  await expect(page.locator('#composer-attach')).toBeVisible();
  return app;
}

async function select(page) {
  const chooser = page.waitForEvent('filechooser');
  await page.locator('#composer-attach').click();
  await (await chooser).setFiles(image);
  await page.getByRole('button', { name: 'Upload to workspace', exact: true }).click();
  await expect(page.locator('.composer .mention-chip').filter({ hasText: 'two-colors.png' })).toBeVisible();
}

async function paste(page) {
  await page.locator('#task').evaluate((target, png) => {
    const transfer = new DataTransfer();
    transfer.items.add(new File([Uint8Array.from(atob(png), c => c.charCodeAt(0))], 'pasted.png', { type: 'image/png' }));
    target.dispatchEvent(new ClipboardEvent('paste', { clipboardData: transfer, bubbles: true, cancelable: true }));
  }, png);
  await page.getByRole('button', { name: 'Upload to workspace', exact: true }).click();
  await expect(page.locator('.composer .mention-chip').filter({ hasText: 'pasted.png' })).toBeVisible();
}

test('image attachments send as workspace file links while durable image history still renders after reload', async ({ page }) => {
  const app = await open(page);
  await select(page);
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(r => r.method === 'agent.start')?.params.task).toContain(
    '<file path=".openseek/attachments/upload-1/two-colors.png"/>',
  );
  const request = app.requests.find(r => r.method === 'agent.start');
  expect(request.params.images).toEqual([]);
  await expect(page.locator('.composer .mention-chip')).toHaveCount(0);
  const event = { sequence: 18, item: { kind: 'user', payload: {
    content: [{ type: 'text', text: '' }, { type: 'image', media_type: 'image/png', data: png }],
    submission_id: request.params.submission_id,
  } } };
  app.sessionEvents.push(event);
  app.notify('session.event', { session: 'session-1', session_root: '/workspace/.openseek', sequence: 18, event });
  await expect(page.locator('.user-image')).toHaveAttribute('src', url);
  await expect.poll(() => page.locator('.user-image').evaluate(img => img.naturalWidth)).toBeGreaterThan(0);
  await page.reload();
  await app.openSession();
  await expect(page.locator('.user-image')).toHaveAttribute('src', url);
});

test('pasted images attach as workspace file links on non-vision models without warnings', async ({ page }) => {
  const app = await open(page);
  await page.locator('#openseek-model-picker').click();
  await page.getByRole('option', { name: 'DeepSeek Pro', exact: true }).click();
  await page.locator('#task').fill('Keep this draft');
  await paste(page);
  await expect(page.locator('.composer').getByRole('alert')).toHaveCount(0);
  await expect(page.locator('#task')).toHaveValue('Keep this draft');
  await page.locator('#send').click();
  await expect.poll(() => app.requests.find(r => r.method === 'agent.start')?.params.task).toContain(
    '<file path=".openseek/attachments/upload-1/pasted.png"/>',
  );
  expect(app.requests.find(r => r.method === 'agent.start').params.images).toEqual([]);
});
