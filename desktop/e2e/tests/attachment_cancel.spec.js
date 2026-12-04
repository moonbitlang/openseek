import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

async function openNative(page, pick, prepare) {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  app.onRpc('host.pick_attachment', () => pick());
  if (prepare) app.onRpc('fs.prepare_attachment', () => prepare());
  await app.installNative();
  await page.goto('/index.html');
  await page.getByRole('main').waitFor();
  await page.locator('#task').fill('Keep this draft');
  return app;
}

test('native picker cancellation, failure, and delayed attachment preparation preserve the draft', async ({ page }) => {
  let mode = 'cancel';
  let cancel;
  let finish;
  const app = await openNative(
    page,
    () => {
      if (mode === 'cancel') return new Promise(resolve => { cancel = () => resolve({}); });
      if (mode === 'error') throw new Error('picker failed');
      return { path: '/workspace/report.pdf' };
    },
    () => new Promise(resolve => { finish = () => resolve({ kind: 'reference', path: 'report.pdf' }); }),
  );
  // Repeated picker cancellations leave the draft usable without preparing anything.
  for (let attempt = 0; attempt < 3; attempt++) {
    await page.getByRole('button', { name: 'Attach files', exact: true }).click();
    await expect.poll(() => app.requests.filter(r => r.method === 'host.pick_attachment').length).toBe(attempt + 1);
    await expect(page.getByRole('button', { name: 'Model', exact: true })).toBeEnabled();
    await expect(page.locator('#send')).toBeEnabled();
    await expect(page.getByText('Reading attachments…', { exact: true })).toBeHidden();
    cancel();
    await expect(page.locator('#task')).toHaveValue('Keep this draft');
  }
  expect(app.requests.some(r => r.method === 'fs.prepare_attachment')).toBe(false);

  // Picker failure shows an error without blocking the draft.
  mode = 'error';
  await page.getByRole('button', { name: 'Attach files', exact: true }).click();
  await expect(page.getByRole('alert').filter({ hasText: 'picker failed' })).toBeVisible();
  await expect(page.locator('#send')).toBeEnabled();
  await expect(page.getByRole('button', { name: 'Model', exact: true })).toBeEnabled();
  await expect(page.getByText('Reading attachments…', { exact: true })).toBeHidden();
  expect(app.requests.some(r => r.method === 'fs.prepare_attachment')).toBe(false);

  // Selection blocks send only while preparing the selected attachment.
  mode = 'select';
  await page.getByRole('button', { name: 'Attach files', exact: true }).click();
  await expect.poll(() => app.requests.filter(r => r.method === 'fs.prepare_attachment').length).toBe(1);
  await expect(page.locator('#send')).toBeDisabled();
  await expect(page.getByRole('button', { name: 'Model', exact: true })).toBeDisabled();
  finish();
  await expect(page.locator('.mention-chip').filter({ hasText: 'report.pdf' })).toBeVisible();
  await expect(page.locator('#send')).toBeEnabled();
  await expect(page.getByRole('button', { name: 'Model', exact: true })).toBeEnabled();
});

test('markdown native selection becomes a workspace attachment', async ({ page }) => {
  const app = await openNative(page, () => ({ path: '/workspace/notes.md' }),
    () => ({ kind: 'reference', path: 'notes.md' }));
  await page.getByRole('button', { name: 'Attach files', exact: true }).click();
  await expect(page.locator('.mention-chip').filter({ hasText: 'notes.md' })).toBeVisible();
  await expect(page.locator('#send')).toBeEnabled();
  expect(app.requests.some(r => r.method === 'fs.prepare_attachment')).toBe(true);
});

test('backend attachment refusals show their reason without blocking the draft', async ({ page }) => {
  const app = await openNative(page, () => ({ path: '/workspace/archive.zip' }),
    () => ({ kind: 'refused', message: 'choose a supported document' }));
  await page.getByRole('button', { name: 'Attach files', exact: true }).click();
  await expect(page.getByRole('alert').filter({ hasText: 'Could not attach file: choose a supported document' })).toBeVisible();
  await expect(page.locator('#send')).toBeEnabled();
  expect(app.requests.some(r => r.method === 'fs.prepare_attachment')).toBe(true);
});

test('native picker failure shows an error without blocking the draft', async ({ page }) => {
  const app = await openNative(page, () => { throw new Error('picker failed'); });
  await page.getByRole('button', { name: 'Attach files', exact: true }).click();
  await expect(page.getByRole('alert').filter({ hasText: 'picker failed' })).toBeVisible();
  await expect(page.locator('#send')).toBeEnabled();
  await expect(page.getByRole('button', { name: 'Model', exact: true })).toBeEnabled();
  await expect(page.getByText('Reading attachments…', { exact: true })).toBeHidden();
  expect(app.requests.some(r => r.method === 'fs.prepare_attachment')).toBe(false);
});
test('a rejected native image selection leaves the draft usable after the warning expires', async ({ page }) => {
  await openNative(page, () => ({ path: '/workspace/shot.png' }),
    () => ({ kind: 'image', name: 'shot.png', url: 'data:image/png;base64,YQ==' }));
  await page.getByRole('button', { name: 'Model', exact: true }).click();
  await page.getByRole('option', { name: 'DeepSeek Pro', exact: true }).click();
  await page.clock.install();
  await page.getByRole('button', { name: 'Attach files', exact: true }).click();
  const warning = page.locator('.composer').getByRole('alert');
  await expect(warning).toBeVisible();
  await page.clock.fastForward(3100);
  await expect(warning).toBeHidden();
  await expect(page.locator('#task')).toHaveValue('Keep this draft');
  await expect(page.locator('#send')).toBeEnabled();
});
