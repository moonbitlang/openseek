import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('packaged assets stay under /assets/ across navigation and reload: host base', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture assets' } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: '```mermaid\nflowchart LR\nAsset --> Loaded\n```\n\n```d2\nasset -> loaded\n```' } } },
  ];
  await app.install();
  // Proton prepends its own root base before running application scripts;
  // root-absolute resource paths do not depend on it.
  await page.route('**/index.html*', async route => {
    const response = await route.fetch();
    const origin = new URL(route.request().url()).origin;
    await route.fulfill({ response, body: (await response.text()).replace(
      '<head>', `<head><base href="${origin}/">`,
    ) });
  });
  const assets = [];
  page.on('response', response => {
    const type = response.request().resourceType();
    const pathname = new URL(response.url()).pathname;
    if (['script', 'stylesheet', 'font'].includes(type) || pathname.endsWith('.wasm')) {
      assets.push({ url: response.url(), status: response.status() });
    }
  });
  await page.goto('/index.html?device=device-a');
  await expect(page.locator('base')).toHaveCount(1);
  await app.openSession();
  await expect(page.locator('.chat-mermaid svg')).toContainText('Loaded');
  await expect(page.locator('[data-diagram-language="diago"] svg:not(svg svg)')).toBeVisible();
  await page.reload();
  await expect(page.locator('.chat-mermaid svg')).toContainText('Loaded');
  await expect(page.locator('[data-diagram-language="diago"] svg:not(svg svg)')).toBeVisible();
  expect(assets.some(asset => asset.url.endsWith('/assets/frontend.js'))).toBe(true);
  expect(assets.some(asset => asset.url.endsWith('/assets/diagrams.wasm'))).toBe(true);
  expect(assets.some(asset => asset.url.endsWith('/assets/mermaid/mermaid.esm.min.mjs'))).toBe(true);
  for (const asset of assets) {
    expect(new URL(asset.url).pathname).toMatch(/^\/assets\//);
    expect(asset.status).toBe(200);
  }
});

test('plain conversation without diagrams does not fetch Mermaid or diagram assets', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Say hello' } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: 'Plain text reply without diagrams.' } } },
  ];
  await app.install();
  const requests = [];
  page.on('response', response => {
    const type = response.request().resourceType();
    if (type === 'script' || type === 'fetch') requests.push(response.url());
  });
  await page.goto('/index.html?device=device-a');
  await app.openSession();
  await expect(page.locator('#transcript')).toContainText('Plain text reply without diagrams.');
  expect(requests.some(url => url.includes('/mermaid/'))).toBe(false);
  expect(requests.some(url => url.endsWith('/assets/diagrams.wasm'))).toBe(false);
});
