import { test, expect } from './support/test.js';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

test('code stays scrollable after expanding and restoring the panel', { tag: '@motion' }, async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  app.workingFiles['src/main.mbt'] = Array.from({ length: 120 }, (_, i) => `// source line ${i}`).join('\n');
  app.workingFiles['README.md'] = '# Resize fixture\n\nA Markdown view.\n';
  await app.install();
  await app.goto();
  await app.openSession();
  await app.openQuickOpen();
  await page.getByRole('option', { name: /src\/main\.mbt/ }).click();
  const host = page.locator('#viewer-host');
  await expect(host.locator('.view-lines')).toBeVisible();
  const scrollToLine = async (delta, number) => {
    // Scroll on the far side of the resized code area: a stale narrow widget
    // can leave that part of the expanded panel unresponsive to input.
    const { width, height } = await host.boundingBox();
    await host.hover({ position: { x: Math.floor(width * 0.8), y: Math.floor(height / 2) } });
    await page.mouse.wheel(0, delta);
    await expect(host.locator('.view-line').filter({ hasText: new RegExp(`source\\s+line\\s+${number}\\s*$`) })).toBeInViewport();
  };
  for (const name of ['Expand panel', 'Restore panel', 'Expand panel', 'Restore panel']) {
    await page.getByRole('button', { name, exact: true }).click();
    // Wait for the real CSS transition, without a window resize or another
    // editor action that could accidentally repair stale widget geometry.
    await expect.poll(() => page.locator('.content').evaluate(element =>
      element.getAnimations().length,
    )).toBe(0);
    if (name === 'Expand panel') await scrollToLine(10000, 119);
    else await scrollToLine(-10000, 0);
  }
  // Resizing a different surface must not leave source geometry stale when
  // the code tab becomes visible again.
  await app.openQuickOpen();
  await page.getByRole('option', { name: /README\.md/ }).click();
  await expect(page.locator('#markdown-viewer-host')).toBeVisible();
  await expect(host).toBeHidden();
  await page.getByRole('button', { name: 'Expand panel', exact: true }).click();
  await expect.poll(() => page.locator('.content').evaluate(element =>
    element.getAnimations().length,
  )).toBe(0);
  await app.openQuickOpen();
  await page.getByRole('option', { name: /src\/main\.mbt/ }).click();
  await expect(host.locator('.view-lines')).toBeVisible();
  await scrollToLine(10000, 119);
});

test('editor and tree resize handles suspend editor mouse events until the drag ends', async ({ page }) => {
  const app = new DesktopBrowserHarness(page);
  await app.install();
  await app.goto();
  await app.openSession();
  await app.openQuickOpen();
  await page.getByRole('option', { name: /src\/main\.mbt/ }).click();

  const viewer = page.locator('#viewer-host');
  await expect(viewer).toBeVisible();
  const content = viewer.locator('.view-lines');
  await expect(content).toBeVisible();
  // Observe actual browser hit testing, rather than dispatching synthetic
  // events, which would bypass pointer-events and still reach the editor.
  await viewer.evaluate(element => {
    element.dataset.testMouseMoves = '0';
    element.addEventListener('mousemove', () => {
      element.dataset.testMouseMoves = String(Number(element.dataset.testMouseMoves) + 1);
    }, true);
  });

  for (const handleSelector of ['.tree-resize-handle', '.editor-resize-handle']) {
    if (handleSelector === '.tree-resize-handle') {
      await page.getByTitle('Show file tree', { exact: true }).click();
    } else {
      await page.getByTitle('Hide file tree', { exact: true }).click();
    }
    await page.mouse.move(2, 2);
    await viewer.evaluate(element => { element.dataset.testMouseMoves = '0'; });
    await content.hover();
    await expect.poll(() => viewer.getAttribute('data-test-mouse-moves'))
      .not.toBe('0');

    const handle = page.locator(handleSelector);
    await expect(handle).toBeVisible();
    await handle.hover();
    const start = await handle.boundingBox();
    const editorBefore = await viewer.boundingBox();
    await page.mouse.move(start.x + start.width / 2, start.y + start.height / 2);
    await page.mouse.down();
    try {
      await viewer.evaluate(element => { element.dataset.testMouseMoves = '0'; });
      await page.mouse.move(
        editorBefore.x + editorBefore.width * 0.7,
        editorBefore.y + 30,
        { steps: 6 },
      );
      await expect(viewer).toHaveAttribute('data-test-mouse-moves', '0');
      // The document drag listener still receives movement over the disabled
      // viewer, so the divider actually moves while the editor stays quiet.
      await expect.poll(async () => (await handle.boundingBox()).x)
        .not.toBe(start.x);
    } finally {
      await page.mouse.up();
    }

    await page.mouse.move(2, 2);
    await viewer.evaluate(element => { element.dataset.testMouseMoves = '0'; });
    await content.hover();
    await expect.poll(() => viewer.getAttribute('data-test-mouse-moves'))
      .not.toBe('0');
  }
});
