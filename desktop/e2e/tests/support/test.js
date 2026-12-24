import { test as base, expect } from '@playwright/test';

// Playwright clicks only an element whose box is unchanged across two
// animation frames. Transitions and entrance animations keep moving the target,
// so each affected click retries for up to 720ms. Tests run without motion
// unless they are tagged `@motion` because they check motion itself.
const stillCSS = '*, *::before, *::after { transition: none !important; animation: none !important; }';

// Track mounted xterm instances so terminal specs can read the active buffer
// whether xterm renders through WebGL (<canvas>) or falls back to DOM rows.
const installTerminalReader = () => {
  const terminals = new WeakMap();
  let bundle;
  Object.defineProperty(globalThis, '__openseek_xterm', {
    configurable: true,
    get() {
      return bundle;
    },
    set(value) {
      if (value && typeof value.Terminal === 'function') {
        const BaseTerminal = value.Terminal;
        bundle = {
          ...value,
          Terminal: class extends BaseTerminal {
            open(parent) {
              super.open(parent);
              if (parent) terminals.set(parent, this);
              if (this.element) terminals.set(this.element, this);
            }
          },
        };
      } else {
        bundle = value;
      }
    },
  });
  globalThis.__openseek_e2e_terminal_text = el => {
    if (!el) return '';
    const host = el.closest?.('.terminal-instance') ?? el;
    const term =
      terminals.get(el) ||
      terminals.get(host) ||
      terminals.get(host?.querySelector?.('.xterm'));
    if (!term) {
      return el.querySelector?.('.xterm-rows')?.textContent ?? el.textContent ?? '';
    }
    const buf = term.buffer?.active;
    if (!buf) return '';
    const start = buf.viewportY ?? 0;
    const end = Math.min(buf.length, start + (term.rows ?? buf.length));
    const lines = [];
    for (let i = start; i < end; i++) {
      const line = buf.getLine(i);
      if (line) lines.push(line.translateToString(true));
    }
    return lines.join('\n');
  };
};

export async function terminalText(locator) {
  if (await locator.count() === 0) return '';
  return locator.evaluate(el => globalThis.__openseek_e2e_terminal_text(el));
}

export const test = base.extend({
  context: async ({ context }, use, testInfo) => {
    await context.addInitScript(installTerminalReader);
    if (!testInfo.tags.includes('@motion')) {
      // A constructed sheet adds no DOM node that a test could observe.
      await context.addInitScript(css => {
        const sheet = new CSSStyleSheet();
        sheet.replaceSync(css);
        document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
      }, stillCSS);
    }
    await use(context);
  },
  page: async ({ page }, use, testInfo) => {
    const pageErrors = [];
    page.on('pageerror', error => pageErrors.push(error.message));
    await use(page);
    if (!testInfo.tags.includes('@allow-pageerror')) {
      expect(pageErrors, 'Unexpected uncaught page errors').toEqual([]);
    }
  },
});

export { expect };
