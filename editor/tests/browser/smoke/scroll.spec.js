import { promises as fs } from 'node:fs';
import { expect, test } from '../support/test.js';
import {
  collectReadonlyEvents,
  lastScrollTop,
  openWorkspaceFile,
} from '../support/app.js';

const largeFixture = 'tests/fixtures/workspace/src/generated_scroll.mbt';

test.beforeAll(async () => {
  const wideComment = `// ${'wide_horizontal_scroll_segment_'.repeat(12)}`;
  const chunks = [wideComment];
  for (let i = 0; i < 2000; i++) {
    chunks.push(`///|\npub fn generated_value_${i}() -> Int {\n  ${i}\n}\n`);
  }
  await fs.writeFile(largeFixture, chunks.join('\n'), 'utf8');
});

test.afterAll(async () => {
  await fs.rm(largeFixture, { force: true });
});

test('wheel input scrolls the editor and emits a view scroll event', async ({
  page,
}) => {
  const events = collectReadonlyEvents(page);
  await page.goto('/');
  await openWorkspaceFile(page, 'src/generated_scroll.mbt', { waitForActiveReveal: false });

  const editorScrollable = page.locator('.monaco-scrollable-element.editor-scrollable');
  await editorScrollable.hover();

  const scrollEventsBefore = events.count('view:scroll');
  await page.mouse.wheel(0, 720);
  await expect
    .poll(() => lastScrollTop(events), { timeout: 3_000 })
    .toBeGreaterThan(0);
  expect(events.count('view:scroll')).toBeGreaterThan(scrollEventsBefore);
});

test('scrolls wheel input through the Monaco delta pipeline at integer positions', async ({ page }) => {
  const events = collectReadonlyEvents(page);
  await page.goto('/');
  await openWorkspaceFile(page, 'src/generated_scroll.mbt', { waitForActiveReveal: false });

  const editorScrollable = page.locator('.monaco-scrollable-element.editor-scrollable');
  await editorScrollable.hover();
  // `StandardWheelEvent` (`deltaY / 40`) x `SCROLL_WHEEL_SENSITIVITY` (50):
  // a 72px pixel-mode wheel delta scrolls 90px, 1.25x, like Monaco.
  await page.mouse.wheel(0, 72);
  await expect.poll(() => lastScrollTop(events), { timeout: 3_000 }).toBe(90);

  // The shared lines-content rail stays on whole-pixel top/left properties;
  // projected layers do not add their own transforms.
  const rail = await page.evaluate(() => {
    const linesContent = document.querySelector('.lines-content');
    return {
      top: linesContent.style.top,
      left: linesContent.style.left,
      viewLinesTransform: document.querySelector('.view-lines').style.transform,
      zonesTransform: document.querySelector('.view-zones').style.transform,
      widgetsTransform: document.querySelector('.contentWidgets').style.transform,
      cursorsTransform: document.querySelector('.cursors-layer').style.transform,
    };
  });
  expect(rail.top).toMatch(/^-?\d+px$/);
  expect(rail.left).toMatch(/^-?\d+px$/);
  expect(rail.viewLinesTransform).toBe('');
  expect(rail.zonesTransform).toBe('');
  expect(rail.widgetsTransform).toBe('');
  expect(rail.cursorsTransform).toBe('');
});

function lastScrollLeft(events) {
  const latest = events.messages
    .filter((event) => event.includes('view:scroll'))
    .at(-1);
  if (!latest) {
    return 0;
  }
  const match = latest.match(/"scrollLeft":([0-9.]+)/);
  return match ? Number(match[1]) : 0;
}

test('touch-dragging the horizontal scrollbar thumb scrolls continuously and clears active state on end and cancel', async ({
  browser,
}) => {
  const context = await browser.newContext({ hasTouch: true });
  const page = await context.newPage();
  try {
    const events = collectReadonlyEvents(page);
    await page.goto('/');
    await openWorkspaceFile(page, 'src/generated_scroll.mbt', {
      waitForActiveReveal: false,
    });

    const editorScrollable = page.locator(
      '.monaco-scrollable-element.editor-scrollable',
    );
    await editorScrollable.hover();

    const thumb = page.locator(
      '.monaco-scrollable-element.editor-scrollable > .scrollbar.horizontal > .slider',
    );
    let geometry;
    await expect
      .poll(async () => {
        geometry = await thumb.evaluate((node) => {
          const track = node.parentElement;
          if (!track) return null;
          const trackRect = track.getBoundingClientRect();
          const thumbRect = node.getBoundingClientRect();
          return {
            trackWidth: trackRect.width,
            thumbLeft: thumbRect.left,
            thumbTop: thumbRect.top,
            thumbWidth: thumbRect.width,
            thumbHeight: thumbRect.height,
          };
        });
        return (
          Boolean(geometry) &&
          geometry.thumbWidth > 0 &&
          geometry.trackWidth - geometry.thumbWidth >= 40
        );
      })
      .toBeTruthy();

    const cdp = await context.newCDPSession(page);
    const startX = Math.round(geometry.thumbLeft + Math.min(16, geometry.thumbWidth / 2));
    const startY = Math.round(geometry.thumbTop + geometry.thumbHeight / 2);
    const dragDistance = Math.min(
      80,
      Math.floor((geometry.trackWidth - geometry.thumbWidth) * 0.6),
    );

    await cdp.send('Input.dispatchTouchEvent', {
      type: 'touchStart',
      touchPoints: [{ x: startX, y: startY, id: 1 }],
    });
    for (let step = 1; step <= 6; step++) {
      const x = Math.round(startX + (dragDistance * step) / 6);
      await cdp.send('Input.dispatchTouchEvent', {
        type: 'touchMove',
        touchPoints: [{ x, y: startY, id: 1 }],
      });
    }
    await expect
      .poll(() => lastScrollLeft(events), { timeout: 3_000 })
      .toBeGreaterThan(20);
    await cdp.send('Input.dispatchTouchEvent', {
      type: 'touchEnd',
      touchPoints: [],
    });
    await expect(thumb).not.toHaveClass(/\bactive\b/);

    // Verify interrupted touch gestures (touchCancel -> pointercancel) also release active state.
    const currentBox = await thumb.boundingBox();
    expect(currentBox).not.toBeNull();
    const cancelX = Math.round(currentBox.x + Math.min(16, currentBox.width / 2));
    const cancelY = Math.round(currentBox.y + currentBox.height / 2);
    await cdp.send('Input.dispatchTouchEvent', {
      type: 'touchStart',
      touchPoints: [{ x: cancelX, y: cancelY, id: 2 }],
    });
    await expect(thumb).toHaveClass(/\bactive\b/);
    await cdp.send('Input.dispatchTouchEvent', {
      type: 'touchCancel',
      touchPoints: [],
    });
    await expect(thumb).not.toHaveClass(/\bactive\b/);
  } finally {
    await context.close();
  }
});
