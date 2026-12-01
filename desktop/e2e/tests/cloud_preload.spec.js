import { readFile } from 'node:fs/promises';
import { cloudPage } from '../../package/cloud-page.mjs';
import { test, expect } from './support/test.js';

const index = await readFile(new URL('../../index.html', import.meta.url), 'utf8');
const site = 'https://moonbit365.com';
const cdn = 'https://seekmoon-assets.moonbitlang.cn';
const path = '/console/releases/vbrowser-3.1/assets/frontend.js';

for (const delivery of ['hit', 'error', 'stalled']) {
  test(`Cloud entry uses one versioned module on CDN ${delivery}`, async ({ page }) => {
    const requests = [];
    const cdnStarted = Promise.withResolvers();
    const allowCdn = Promise.withResolvers();
    const allowParser = Promise.withResolvers();
    await page.route('**/*', async route => {
      const url = route.request().url();
      requests.push(url);
      if (url === site + '/cloud') {
        return route.fulfill({ contentType: 'text/html', body: cloudPage(index, 'vbrowser-3.1') });
      }
      if (url === site + '/assets/xterm.js') await allowParser.promise;
      if (url === cdn + path) {
        cdnStarted.resolve();
        if (delivery === 'error') return route.abort();
        if (delivery === 'stalled') await allowCdn.promise;
      }
      if (url.endsWith(path)) {
        return route.fulfill({
          contentType: 'text/javascript',
          headers: { 'Access-Control-Allow-Origin': site },
          body: 'window.executions = [...(window.executions || []), import.meta.url]',
        });
      }
      return route.fulfill({ contentType: url.endsWith('.css') ? 'text/css' : 'text/javascript', body: '' });
    });

    try {
      await page.goto(site + '/cloud', { waitUntil: 'commit' });
      // The blocking xterm script still holds the parser above the module entry.
      await cdnStarted.promise;
      allowParser.resolve();
      const selected = (delivery === 'hit' ? cdn : site) + path;
      await expect.poll(() => page.evaluate(() => window.executions), { timeout: 10_000 }).toEqual([selected]);
      allowCdn.resolve();
      await page.waitForLoadState('networkidle');
      expect(await page.evaluate(() => window.executions)).toEqual([selected]);
      expect(requests.filter(url => url === cdn + path)).toHaveLength(1);
      expect(requests.filter(url => url === site + path)).toHaveLength(delivery === 'hit' ? 0 : 1);
      expect(requests).not.toContain(site + '/browser/releases/current.json');
    } finally {
      allowCdn.resolve();
      allowParser.resolve();
    }
  });
}
