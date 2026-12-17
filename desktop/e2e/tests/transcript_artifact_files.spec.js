import { test, expect } from './support/test.js';
import { readFileSync, mkdirSync } from 'node:fs';
import { DesktopBrowserHarness } from './support/desktop_browser_harness.js';

// Use a small HTML fixture by default. OPENSEEK_ARTIFACT_HTML supplies a compiled
// application for the same preview checks.
const sample = process.env.OPENSEEK_ARTIFACT_HTML
  ? readFileSync(process.env.OPENSEEK_ARTIFACT_HTML, 'utf8')
  : `<!doctype html><html><head><style>body{margin:0;font:14px system-ui}svg{width:100%;height:auto}button{padding:8px}[role=tooltip]{position:absolute;top:20px;left:100px;background:white}</style></head><body>
    <svg viewBox="0 0 760 400"><text x="280" y="30">Weekly revenue</text><polyline stroke="#2563eb" fill="none" points="60,300 200,220 340,250 480,160 620,100"/></svg>
    <button aria-pressed="true">Actual</button><div role="tooltip" hidden>19</div>
    <script>const svg=document.querySelector('svg'),tip=document.querySelector('[role=tooltip]'),button=document.querySelector('button');svg.onpointermove=()=>tip.hidden=false;svg.onpointerleave=()=>tip.hidden=true;button.onclick=()=>{const show=button.getAttribute('aria-pressed')!=='true';button.setAttribute('aria-pressed',String(show));svg.querySelector('polyline').style.display=show?'':'none';tip.hidden=true;};</script></body></html>`;

const fence = name => '```openseek-file artifact\nscratch/artifact/' + name + '\n```';
function history(answer) {
  return [
    { sequence: 1, item: { kind: 'user', payload: { content: 'Show the browser fixture: compare the weekly revenue.' } } },
    { sequence: 2, item: { kind: 'assistant', payload: { content: answer } } },
    { sequence: 3, item: { kind: 'terminal', payload: { kind: 'finished', message: answer } } },
  ];
}

function fixture(page, answer) {
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = history(answer);
  app.onRpc('fs.read_file', request => ({
    kind: 'content', absolute: request.params.root + '/' + request.params.path, content: request.params.path.endsWith('.html') ? sample : 'week,revenue\n1,19', sig: 'fixture',
  }));
  return app;
}

async function hoverSample(page, frameElement, frame) {
  const point = await frame.locator('svg').evaluate(svg => {
    const line = svg.querySelector('polyline[stroke="#2563eb"]');
    const [x, y] = line.getAttribute('points').trim().split(/\s+/)[1].split(',').map(Number);
    const point = svg.createSVGPoint(); point.x = x; point.y = y;
    const client = point.matrixTransform(svg.getScreenCTM());
    return { x: client.x, y: client.y };
  });
  const box = await frameElement.boundingBox();
  await page.mouse.move(box.x + point.x, box.y + point.y);
  await expect(frame.getByRole('tooltip')).toContainText('19');
}

test('file artifacts preserve their interactive application in minimal answers', async ({ page }) => {
  await page.addInitScript(() => {
    if (window === window.top) localStorage.setItem('openseek.minimal_transcript', 'true');
  });
  const app = fixture(page, 'Revenue exceeded the forecast.\n\n' + fence('chart.html') + '\n\nWeek 5 was highest.');
  await app.install(); await app.goto(); await app.openSession();
  const element = page.locator('#transcript .chat-artifact-frame');
  const frame = page.frameLocator('#transcript .chat-artifact-frame');
  await expect(frame.locator('svg')).toBeVisible();
  await element.scrollIntoViewIfNeeded();
  await hoverSample(page, element, frame);
  await frame.getByRole('button', { name: 'Actual', exact: true }).click();
  await expect(frame.getByRole('button', { name: 'Actual', exact: true })).toHaveAttribute('aria-pressed', 'false');
  await frame.getByRole('button', { name: 'Actual', exact: true }).click();
  await page.locator('#task').fill('Keep the chart while I type.');
  await expect(frame.getByRole('button', { name: 'Actual', exact: true })).toHaveAttribute('aria-pressed', 'true');
  const request = app.requests.find(request => request.method === 'fs.read_file');
  expect(request.params).toEqual({ root: '/workspace', path: '.openseek/sessions/session-1/scratch/artifact/chart.html', max_bytes: 8 * 1024 * 1024 });
  expect(await frame.locator('body').evaluate(() => {
    try { void parent.document.body; return false; } catch { return true; }
  })).toBe(true);
  expect(await frame.locator('body').evaluate(async () => {
    try { await fetch('https://example.com/'); return false; } catch { return true; }
  })).toBe(true);
  if (process.env.OPENSEEK_UI_CAPTURE_DIR) {
    mkdirSync(process.env.OPENSEEK_UI_CAPTURE_DIR, { recursive: true });
    await page.locator('#task').fill('');
    await hoverSample(page, element, frame);
    await page.screenshot({ path: `${process.env.OPENSEEK_UI_CAPTURE_DIR}/artifact-file-chart.png` });
  }
  await page.setViewportSize({ width: 390, height: 844 });
  await element.scrollIntoViewIfNeeded();
  await page.emulateMedia({ colorScheme: 'dark' });
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark');
  expect(await frame.locator('body').evaluate(() => matchMedia('(prefers-color-scheme: dark)').matches)).toBe(true);
  await expect(frame.getByRole('button', { name: 'Actual', exact: true })).toHaveAttribute('aria-pressed', 'true');
  if (process.env.OPENSEEK_UI_CAPTURE_DIR) {
    await page.screenshot({ path: `${process.env.OPENSEEK_UI_CAPTURE_DIR}/artifact-file-chart-dark-narrow.png` });
  }
});

test('repeated references share a file read but keep independent application state', async ({ page }) => {
  const app = fixture(page, fence('chart.html') + '\n\n' + fence('chart.html'));
  await app.install(); await app.goto(); await app.openSession();
  const first = page.frameLocator('.chat-artifact-frame').nth(0);
  const second = page.frameLocator('.chat-artifact-frame').nth(1);
  await expect(first.locator('svg')).toBeVisible();
  await expect(second.locator('svg')).toBeVisible();
  await first.getByRole('button', { name: 'Actual', exact: true }).click();
  await expect(first.getByRole('button', { name: 'Actual', exact: true })).toHaveAttribute('aria-pressed', 'false');
  await expect(second.getByRole('button', { name: 'Actual', exact: true })).toHaveAttribute('aria-pressed', 'true');
  expect(app.requests.filter(request => request.method === 'fs.read_file')).toHaveLength(1);
});

test('non-HTML and oversized artifact cards resolve their owning file without executing partial HTML', async ({ page }) => {
  const app = fixture(page, fence('revenue.csv') + '\n\n' + fence('large.html'));
  app.onRpc('fs.read_file', (request, next) => request.params.path.endsWith('large.html')
    ? { kind: 'oversized' }
    : next());
  await app.install(); await app.goto(); await app.openSession();
  await expect(page.getByRole('button', { name: 'Open large.html', exact: true })).toBeVisible();
  await expect(page.locator('[data-transcript-artifact$="large.html"] [data-artifact-error]')).toBeVisible();
  await expect(page.locator('.chat-artifact-frame')).toBeHidden();
  await page.getByRole('button', { name: 'Open revenue.csv', exact: true }).click();
  await expect.poll(() => app.requests.filter(request => request.method === 'host.open_path' || request.method === 'host.open_path_preview').length).toBeGreaterThan(0);
  const open = app.requests.find(request => request.method === 'host.open_path' || request.method === 'host.open_path_preview');
  expect(open.params.path).toBe('.openseek/sessions/session-1/scratch/artifact/revenue.csv');
  expect(open.params.cwd).toBe('/workspace');
});

test('tall interactive artifacts expand beyond 2000px without an inner scrollbar and shrink back on toggle', async ({ page }) => {
  const tallSample = `<!doctype html><html><head><style>
    body{margin:0;background:transparent}
    #panel{height:2600px;background:#eee}
    #panel.compact{height:240px}
  </style></head><body>
    <button id="toggle" type="button">Compact</button>
    <div id="panel"></div>
    <script>
      const btn = document.getElementById('toggle');
      const panel = document.getElementById('panel');
      btn.onclick = () => {
        const compact = panel.classList.toggle('compact');
        btn.textContent = compact ? 'Expand' : 'Compact';
      };
    </script>
  </body></html>`;
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = history(fence('planner.html'));
  app.onRpc('fs.read_file', request => ({
    kind: 'content',
    absolute: request.params.root + '/' + request.params.path,
    content: tallSample,
    sig: 'fixture',
  }));
  await app.install(); await app.goto(); await app.openSession();
  const element = page.locator('#transcript .chat-artifact-frame');
  const frame = page.frameLocator('#transcript .chat-artifact-frame');
  await expect(frame.locator('#toggle')).toBeVisible();
  expect(await frame.locator('body').evaluate(() => document.compatMode)).toBe('CSS1Compat');
  expect(await frame.locator('body').evaluate(() => getComputedStyle(document.documentElement).getPropertyValue('--host-accent').trim())).not.toBe('');
  await expect.poll(async () => (await element.boundingBox())?.height ?? 0).toBeGreaterThan(2500);
  expect(await frame.locator('body').evaluate(() => document.documentElement.scrollHeight <= window.innerHeight + 1)).toBe(true);
  await frame.locator('#toggle').click();
  await expect(frame.locator('#toggle')).toHaveText('Expand');
  await expect.poll(async () => (await element.boundingBox())?.height ?? 9999).toBeLessThan(500);
});

test('boot-time and runtime script errors inside an inline artifact surface visibly even when parent is shadowed', { tag: '@allow-pageerror' }, async ({ page }) => {
  const bootBroken = `<!doctype html><html><head><script>
    throw new Error('boot failed in head');
  </script></head><body>
    <button id="boom" type="button">Break</button>
    <script>
      const parent = null;
      document.getElementById('boom').onclick = () => { throw new Error('boom from click'); };
    </script>
  </body></html>`;
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = history(fence('broken.html'));
  app.onRpc('fs.read_file', request => ({
    kind: 'content',
    absolute: request.params.root + '/' + request.params.path,
    content: bootBroken,
    sig: 'fixture',
  }));
  await app.install(); await app.goto(); await app.openSession();
  const element = page.locator('#transcript .chat-artifact-frame');
  const frame = page.frameLocator('#transcript .chat-artifact-frame');
  await expect(frame.locator('#boom')).toBeVisible();
  await expect(frame.getByRole('alert')).toContainText('boot failed in head');
  await expect.poll(() => element.evaluate(el => getComputedStyle(el).opacity)).toBe('1');
  await frame.locator('#boom').click();
  await expect(frame.getByRole('alert')).toContainText('boom from click');
});

test('inline artifact frame still reveals via host failsafe when the frame never posts a height', async ({ page }) => {
  const silent = `<!doctype html><html><body><script>
    window.requestAnimationFrame = () => 0;
    document.body.remove();
    const p = document.createElement('p');
    p.id = 'bodyless';
    p.textContent = 'Rendered without height message';
    document.documentElement.appendChild(p);
  </script></body></html>`;
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = history(fence('silent.html'));
  app.onRpc('fs.read_file', request => ({
    kind: 'content',
    absolute: request.params.root + '/' + request.params.path,
    content: silent,
    sig: 'fixture',
  }));
  await app.install(); await app.goto(); await app.openSession();
  const element = page.locator('#transcript .chat-artifact-frame');
  const frame = page.frameLocator('#transcript .chat-artifact-frame');
  await expect(frame.locator('#bodyless')).toBeVisible();
  await expect.poll(() => element.evaluate(el => getComputedStyle(el).opacity)).toBe('1');
  await expect.poll(async () => (await element.boundingBox())?.height ?? 0).toBeGreaterThanOrEqual(400);
});

test('inline artifacts scale proportionally and re-measure height when app font size changes', async ({ page }) => {
  const scalable = `<!doctype html><html><head><style>
    body{margin:0;padding:12px;font:14px/1.5 system-ui}
    #copy{font-size:14px;height:140px}
    svg{width:100%;height:auto;display:block}
    [role=tooltip]{position:absolute;top:8px;left:8px;background:white}
  </style></head><body>
    <div id="copy">Scaled text</div>
    <svg viewBox="0 0 600 180"><polyline stroke="#2563eb" fill="none" points="60,140 300,90 540,40"/></svg>
    <div role="tooltip" hidden>19</div>
    <script>
      window.__contextUpdates = [];
      window.openseekArtifact?.onHostContextChange(ctx => window.__contextUpdates.push(ctx));
      const svg = document.querySelector('svg'), tip = document.querySelector('[role=tooltip]');
      svg.onpointermove = () => tip.hidden = false;
      svg.onpointerleave = () => tip.hidden = true;
    </script>
  </body></html>`;
  const app = new DesktopBrowserHarness(page);
  app.sessionEvents = history(fence('scalable.html'));
  app.onRpc('fs.read_file', request => ({
    kind: 'content',
    absolute: request.params.root + '/' + request.params.path,
    content: scalable,
    sig: 'fixture',
  }));
  await app.install(); await app.goto(); await app.openSession();
  const element = page.locator('#transcript .chat-artifact-frame');
  const frame = page.frameLocator('#transcript .chat-artifact-frame');
  await expect(frame.locator('#copy')).toBeVisible();
  await expect.poll(() => element.evaluate(el => getComputedStyle(el).opacity)).toBe('1');

  const initialHeight = (await element.boundingBox()).height;
  const initialCopyHeight = (await frame.locator('#copy').boundingBox()).height;
  expect(await frame.locator('html').evaluate(root => root.currentCSSZoom)).toBeCloseTo(1, 2);
  expect(await frame.locator('body').evaluate(() => window.openseekArtifact.hostContext.fontSize)).toBe(15);

  const mod = await page.evaluate(() =>
    /mac|iphone|ipad|ipod/i.test(navigator.userAgentData?.platform || navigator.platform || '') ? 'Meta' : 'Control',
  );
  await page.locator('#task').focus();
  for (let i = 0; i < 6; i++) {
    await page.keyboard.press(`${mod}+Equal`);
  }
  await expect.poll(() => frame.locator('body').evaluate(() => window.openseekArtifact.hostContext.fontSize)).toBe(21);
  await expect.poll(() => frame.locator('html').evaluate(root => root.currentCSSZoom)).toBeCloseTo(21 / 15, 2);
  await expect.poll(async () => (await frame.locator('#copy').boundingBox()).height).toBeGreaterThan(initialCopyHeight * 1.3);
  await expect.poll(async () => (await element.boundingBox()).height).toBeGreaterThan(initialHeight + 40);
  await expect.poll(() => frame.locator('html').evaluate(root => root.scrollWidth <= root.clientWidth + 1)).toBe(true);
  await expect.poll(() => frame.locator('html').evaluate(root => root.scrollHeight <= window.innerHeight + 1)).toBe(true);
  expect(await frame.locator('body').evaluate(() => window.__contextUpdates.at(-1)?.fontSize)).toBe(21);
  await element.scrollIntoViewIfNeeded();
  await hoverSample(page, element, frame);

  for (let i = 0; i < 9; i++) {
    await page.keyboard.press(`${mod}+Minus`);
  }
  await expect.poll(() => frame.locator('body').evaluate(() => window.openseekArtifact.hostContext.fontSize)).toBe(12);
  await expect.poll(() => frame.locator('html').evaluate(root => root.currentCSSZoom)).toBeCloseTo(12 / 15, 2);
  await expect.poll(async () => (await element.boundingBox()).height).toBeLessThan(initialHeight - 15);
});
