import { expect, gotoBrowserScenario, test } from '../support/test.js';
import {
  expectMoonBitReportPassed,
  installMoonBitReporter,
} from '../support/moonbit_reporter.js';

// Pins Monaco's per-model View lifecycle (setModel = detach-then-attach,
// codeEditorWidget.ts:506): across a model swap the old view's DOM leaves
// the container and a fresh view appears with data-uri/data-mode-id stamps,
// model-scoped view zones are lost, viewer-scoped unmanaged overlays replay,
// text focus carries over, the persistent hover keeps its editor-relative
// geometry, detaching to no model restores the placeholder, and idempotent
// disposal cancels a pending frame while removing owned DOM but retaining the
// host and caller-owned overlay node. The assertions run MoonBit-side in
// tests/browser/moonbit/model_swap except for browser-measured widget geometry.
test('rebuilds the view per model and carries focus across set_model', async ({ page }, testInfo) => {
  const reporter = await installMoonBitReporter(page);
  try {
    await gotoBrowserScenario(page, 'model-swap');

    const hoverMarkerStart = async () => {
      const line = page.locator('.viewer-host .view-line[data-line="1"]');
      await expect(line).toBeVisible();
      const box = await line.boundingBox();
      expect(box).not.toBeNull();
      await page.mouse.move(0, 0);
      await page.mouse.move(box.x + 3, box.y + box.height / 2);
      const hover = page.locator(
        '[data-content-widget="editor.contrib.resizableContentHoverWidget"] .monaco-hover',
      );
      await expect(hover).toBeVisible({ timeout: 3_000 });
      await expect(hover).toContainText('persistent hover diagnostic', {
        timeout: 3_000,
      });
      const hoverBox = await hover.boundingBox();
      expect(hoverBox).not.toBeNull();
      return hoverBox;
    };

    await page.waitForFunction(() => globalThis.__modelSwapPhase === 'model-a');
    const modelAHoverBox = await hoverMarkerStart();
    await page.evaluate(() => globalThis.__modelSwapContinue());

    await page.waitForFunction(() => globalThis.__modelSwapPhase === 'model-b');
    const modelBHoverBox = await hoverMarkerStart();
    expect(
      Math.abs(modelBHoverBox.width - modelAHoverBox.width),
    ).toBeLessThanOrEqual(1);
    await page.evaluate(() => globalThis.__modelSwapContinue());

    await page.waitForFunction(() => globalThis.__modelSwapPhase === 'model-c');
    await page.evaluate(() => globalThis.__modelSwapContinue());

    const report = await reporter.waitForReport(testInfo, { suite: 'model_swap' });
    expectMoonBitReportPassed(report, { suite: 'model_swap' });
  } finally {
    reporter.dispose();
  }
});
