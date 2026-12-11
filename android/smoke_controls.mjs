// Locate Compose controls in the system accessibility tree. WebView descendants
// have their own Playwright locators.
export function androidControls(page, adb) {
  async function nativeControls(label) {
    const path = '/data/local/tmp/openseek-shell.xml';
    try {
      adb('shell', 'uiautomator', 'dump', path);
    } catch (error) {
      // On the API 36 emulator the dumper can be killed during its shutdown,
      // after it has confirmed writing this snapshot.
      if (!String(error.stdout).includes('dumped to: ' + path)) throw error;
    }
    const xml = adb('shell', 'cat', path);
    return page.evaluate(
      ({ xml, label }) => {
        const tree = new DOMParser().parseFromString(xml, 'application/xml');
        return [...tree.querySelectorAll('node')]
          .filter(
            (node) =>
              !node.closest('node[class="android.webkit.WebView"]') &&
              [node.getAttribute('text'), node.getAttribute('content-desc')].includes(label),
          )
          .map((node) => ({ bounds: node.getAttribute('bounds').match(/\d+/g).map(Number) }));
      },
      { xml, label },
    );
  }
  async function press(label, choose, hold) {
    for (let i = 0; i < 8; i++) {
      const row = choose(await nativeControls(label));
      if (!row) continue;
      const [left, top, right, bottom] = row.bounds;
      const x = String(Math.round((left + right) / 2));
      const y = String(Math.round((top + bottom) / 2));
      if (hold) adb('shell', 'input', 'swipe', x, y, x, y, '750');
      else adb('shell', 'input', 'tap', x, y);
      return;
    }
    throw Error('Missing native control ' + label);
  }
  const first = rows => rows[0];
  return {
    nativeControls,
    tap: (label, choose = first) => press(label, choose, false),
    longPress: label => press(label, first, true),
  };
}
