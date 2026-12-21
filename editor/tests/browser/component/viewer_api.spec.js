import { expect, gotoBrowserScenario, test } from '../support/test.js';
import {
  expectMoonBitReportPassed,
  installMoonBitReporter,
} from '../support/moonbit_reporter.js';

test('runs MoonBit viewer API component checks in the browser', async ({ page }, testInfo) => {
  const reporter = await installMoonBitReporter(page);
  try {
    await gotoBrowserScenario(page, 'viewer-api');
    await expect(page.locator('.monaco-editor.readonly-editor')).toContainText(
      'component_answer',
      { timeout: 10_000 },
    );
    const report = await reporter.waitForReport(testInfo, { suite: 'viewer_api' });
    expectMoonBitReportPassed(report, { suite: 'viewer_api' });
    expect(report.metrics.renderedLines).toBeGreaterThan(0);
    expect(report.metrics.viewLines).toBeGreaterThan(report.metrics.modelLines);
    // The 'keeps' continuation of the wrapped long line sits below the
    // viewport: exactly like Monaco, only the lines intersecting the viewport
    // are in the DOM, so it is asserted after the scroll further down.
    const wrappedHoverLine = page.locator('.view-line').filter({ hasText: 'keeps' });
    await expect(wrappedHoverLine).toHaveCount(0);
    const componentZone = page.locator(
      '.component-zone[monaco-view-zone]',
    );
    await expect(componentZone).toContainText('component view zone');
    const braceLine = page.locator('.view-line').filter({ hasText: '{' });
    await expect(braceLine).toHaveCount(1);
    const zoneBox = await componentZone.boundingBox();
    const braceBox = await braceLine.boundingBox();
    expect(zoneBox).not.toBeNull();
    expect(braceBox).not.toBeNull();
    expect(Math.abs(Math.round(braceBox.y - (zoneBox.y + zoneBox.height)))).toBeLessThanOrEqual(1);
    const signatureStart = page.locator('.view-line').filter({ hasText: 'component_answe' });
    // A view segment near the top of the wrapped body line is a stable drag
    // endpoint (the deeper continuations scroll out of reach). The identifier
    // text repeats on the later `.length()` line, so take the first occurrence.
    const bodyEndLine = page
      .locator('.view-line')
      .filter({ hasText: 'really_long_c' })
      .first();
    await expect(signatureStart).toHaveCount(1);
    await expect(bodyEndLine).toBeVisible();
    const startBox = await signatureStart.boundingBox();
    const endBox = await bodyEndLine.boundingBox();
    expect(startBox).not.toBeNull();
    expect(endBox).not.toBeNull();
    await page.mouse.move(startBox.x + 1, startBox.y + startBox.height / 2);
    await page.mouse.down();
    await page.mouse.move(endBox.x + endBox.width - 1, endBox.y + endBox.height / 2, {
      steps: 4,
    });
    await page.mouse.up();
    await expect.poll(() => page.locator('.selected-text').count(), { timeout: 2_000 }).toBeGreaterThan(0);
    const editorRoot = page.locator('.monaco-editor.readonly-editor');
    await editorRoot.evaluate((root) => {
      root.addEventListener(
        'copy',
        (event) => {
          root.__testCopyPayload = {
            plain: event.clipboardData?.getData('text/plain') ?? '',
            html: event.clipboardData?.getData('text/html') ?? '',
          };
        },
        { once: true },
      );
    });
    await page.keyboard.press('ControlOrMeta+C');
    const { plain: copiedText, html: copiedHtml } = await editorRoot.evaluate(
      (root) => root.__testCopyPayload,
    );
    expect(copiedText).toContain('component_answer() -> Int');
    expect(copiedText).toContain('let really_l');
    // The rich clipboard payload must include the same selected source.
    expect(copiedHtml).toContain('component_answer');
    expect(copiedHtml).toContain('really_l');
    // Collapse the drag selection before the later checks.
    await page.locator('.view-line[data-line="1"]').click();
    await expect.poll(() => page.locator('.selected-text').count(), { timeout: 2_000 }).toBe(0);
    // Scroll the wrapped continuation into the viewport (4 line heights).
    // Exact-viewport rendering: lines leaving the viewport leave the DOM, so
    // line 1 disappears and the 'keeps' continuation appears.
    await page.locator('.overflow-guard').hover();
    await page.mouse.wheel(0, 72);
    await expect(page.locator('.view-line[data-line="1"]')).toHaveCount(0, {
      timeout: 2_000,
    });
    await expect(wrappedHoverLine).toHaveCount(1);
    expect(Number(await wrappedHoverLine.getAttribute('data-line'))).toBeGreaterThan(
      report.metrics.modelLines,
    );
    // The warning squiggle renders as an absolutely positioned overlay piece
    // (`<div class="cdr squiggly-warning">`, Monaco's DecorationsOverlay), not
    // as an inline span inside the view line. Its 'keeps' range is only
    // decorated now that the line is inside the rendered viewport.
    await expect(page.locator('.cdr.squiggly-warning')).toHaveCount(1, {
      timeout: 10_000,
    });
    // Hover the 'keeps' glyphs themselves: the hover anchors on the mouse
    // position, and the wrap segment's center is not guaranteed to fall
    // inside the provider's 'keeps' range.
    const keepsPoint = await wrappedHoverLine.evaluate((node) => {
      const walker = document.createTreeWalker(node, NodeFilter.SHOW_TEXT);
      for (let text = walker.nextNode(); text; text = walker.nextNode()) {
        const index = text.textContent.indexOf('keeps');
        if (index < 0) continue;
        const range = document.createRange();
        range.setStart(text, index);
        range.setEnd(text, index + 'keeps'.length);
        const rect = range.getBoundingClientRect();
        return { x: rect.x + rect.width / 2, y: rect.y + rect.height / 2 };
      }
      return null;
    });
    expect(keepsPoint).not.toBeNull();
    const hoverSelector =
      '[data-content-widget="editor.contrib.resizableContentHoverWidget"] .monaco-hover';
    const hover = page.locator(hoverSelector);
    const visibleRows = hover.locator(
      '.monaco-hover-content > .hover-row',
    );
    const expectedRows = [
      'wrapped component diagnostic',
      'wrapped component hover',
    ];
    const expectCompleteHover = async () => {
      await expect(hover).toBeVisible({ timeout: 5_000 });
      await expect(visibleRows).toHaveText(expectedRows, { timeout: 5_000 });
    };

    await page.mouse.move(keepsPoint.x, keepsPoint.y);
    await expectCompleteHover();

    // The widget remains mounted while hidden. Leave the editor, then return
    // to the exact same glyph coordinate so the second render replaces two
    // retained rows instead of benefiting from a different hover target.
    const exitPoint = await page.evaluate(() => ({
      x: Math.max(1, window.innerWidth - 4),
      y: Math.max(1, window.innerHeight - 4),
    }));
    await page.mouse.move(exitPoint.x, exitPoint.y);
    await expect(hover).toBeHidden({ timeout: 2_000 });

    await page.mouse.move(keepsPoint.x, keepsPoint.y);
    await expectCompleteHover();
  } finally {
    reporter.dispose();
  }
});
