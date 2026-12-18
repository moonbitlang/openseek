import { test, expect } from './support/test.js';
import { historyCacheRows } from './support/cloud_history_cache.js';
import { openAccountSettings } from './support/settings.js';
import { CloudHarness, cloudOrigin, sessionA, sessionB, settledResponse } from './support/cloud_harness.js';

for (const desktop of [true, false]) {
  test(`${desktop ? 'desktop files' : 'browser IndexedDB'} reopen cached Cloud turns offline and revalidate them after restart`, async ({ page }) => {
    const cloud = new CloudHarness(page, { desktop });
    const files = new Map();
    let titles = {};
    cloud.historyCache = ({ action, session, page: history, titles: updated }) => {
      if (action === 'save_titles') titles = updated;
      if (action === 'write') files.set(session, history);
      if (action === 'remove') files.delete(session);
      if (action === 'read') return { kind: 'page', page: files.get(session) ?? null };
      if (action === 'list') return {
        kind: 'entries',
        entries: Array.from(files.keys(), session => ({ session, title: titles[session] ?? null })),
      };
      return { kind: 'done' };
    };
    const cache = async () => desktop ? files : new Map((await historyCacheRows(page)).map(row => [row.session, row.page]));
    const seed = (id, title, answer) => cloud.histories.set(id, {
      generating: false,
      messages: [
        { task_id: id, kind: 'user', data: { content: title }, created_at: 1000 },
        { task_id: id, kind: 'assistant_message', data: { content: answer }, created_at: 1001 },
      ],
    });
    seed(sessionA, 'Cached question A', 'Saved reply A');
    seed(sessionB, 'Cached question B', 'Saved reply B');
    await cloud.install();
    await cloud.goto();
    await cloud.open(sessionA);
    await cloud.open(sessionB);
    await expect.poll(async () => (await cache()).size).toBe(2);
    const etag = (await cache()).get(sessionA).etag;
    if (desktop) {
      delete titles[sessionB];
    } else {
      // An upgraded cache can have a page with no catalog row yet.
      await page.evaluate(([origin, session]) => new Promise((resolve, reject) => {
        const open = indexedDB.open('seekmoon.cloud-history.v1');
        open.onerror = () => reject(open.error);
        open.onsuccess = () => {
          const db = open.result;
          const tx = db.transaction(['titles', 'catalog'], 'readwrite');
          const store = tx.objectStore('titles');
          store.get([origin, '123']).onsuccess = event => {
            const row = event.target.result;
            delete row.titles[session];
            store.put(row);
          };
          tx.objectStore('catalog').put({ origin, user: '123', session, label: session });
          tx.oncomplete = () => { db.close(); resolve(); };
          tx.onabort = () => reject(tx.error);
        };
      }), [cloudOrigin, sessionB]);
    }

    let releaseList;
    cloud.pauseList = new Promise(resolve => { releaseList = resolve; });
    cloud.listStatus = 503;
    const offlineHistory = url => url.origin === cloudOrigin && url.pathname === `/v1/sessions/${sessionB}/messages`;
    const offlineRead = route => route.request().method() === 'GET' ? route.abort('failed') : route.fallback();
    await page.route(offlineHistory, offlineRead);
    if (!desktop) await page.addInitScript(() => {
      window.historyPageReads = [];
      for (const api of [IDBObjectStore, IDBIndex]) {
        for (const method of ['getAll', 'get']) {
          const read = api.prototype[method];
          api.prototype[method] = function (...args) {
            const store = this.objectStore || this;
            if (['pages', 'minimalPages'].includes(store.name)) window.historyPageReads.push(store.name);
            return read.apply(this, args);
          };
        }
      }
    });
    await cloud.goto();
    await expect(cloud.row(sessionA)).toHaveText('Cloud fixture A');
    const untitled = cloud.row(sessionB);
    await expect(untitled).toHaveText(/\S/);
    await expect(untitled).not.toContainText(sessionB);
    await expect(untitled).not.toContainText('Cloud fixture B');
    if (!desktop) {
      expect(await page.evaluate(() => window.historyPageReads)).toEqual([]);
    }
    let releaseHistory;
    cloud.pauseHistory = new Promise(resolve => { releaseHistory = resolve; });
    const historyPath = `/v1/sessions/${sessionA}/messages`;
    const read = page.waitForRequest(request => new URL(request.url()).pathname === historyPath && request.method() === 'GET');
    await cloud.row(sessionA).click();
    const firstRead = await read;
    await expect(page.locator('main h1')).toHaveText('Cloud fixture A');
    expect(await firstRead.headerValue('if-none-match')).toBe(etag);
    const transcript = page.locator('#transcript');
    await expect(transcript.getByText('Saved reply A')).toBeVisible();
    await cloud.row(sessionB).click();
    await expect(transcript.getByText('Saved reply B')).toBeVisible();
    await expect(transcript.locator('.transcript-error-message')).toBeVisible();
    releaseHistory();
    releaseList();
    const unchanged = await firstRead.response();
    expect(unchanged.status()).toBe(304);
    expect((await cache()).get(sessionA).etag).toBe(etag);

    const retry = page.locator('aside .console-account-action');
    await expect(retry).toBeVisible();
    cloud.listStatus = 200;
    await page.unroute(offlineHistory, offlineRead);
    await retry.click();
    await expect(cloud.row(sessionA)).toHaveText('Cloud fixture A');
    await expect(cloud.row(sessionB)).toHaveText('Cloud fixture B');
    await cloud.open(sessionA);
    await expect(transcript.getByText('Saved reply A')).toBeVisible();

    seed(sessionA, 'Cached question A', 'Updated reply A');
    await cloud.open(sessionB);
    await cloud.open(sessionA);
    await expect(transcript.getByText('Updated reply A')).toBeVisible();
    await expect.poll(async () => (await cache()).get(sessionA).etag).not.toBe(etag);
    expect(JSON.stringify((await cache()).get(sessionA).session.events)).toContain('Updated reply A');

    const row = cloud.rowContainer(sessionA);
    await row.hover();
    await row.locator('[id$=":actions-trigger"]').click();
    await page.getByRole('menuitem', { name: 'Delete…', exact: true }).click();
    await page.locator('#delete-chat-dialog').getByRole('button', { name: 'Delete permanently', exact: true }).click();
    await expect.poll(async () => (await cache()).has(sessionA)).toBe(false);
    expect((await cache()).has(sessionB)).toBe(true);
    expect(cloud.requests.some(request => request.method === 'DELETE' && request.path === `/v1/sessions/${sessionA}`)).toBe(true);
  });
}

async function changeCacheRows(page, corrupt) {
  await page.evaluate(corrupt => new Promise((resolve, reject) => {
    const request = indexedDB.open('seekmoon.cloud-history.v1');
    request.onerror = () => reject(request.error);
    request.onsuccess = () => {
      const db = request.result;
      const tx = db.transaction('minimalPages', 'readwrite');
      const store = tx.objectStore('minimalPages');
      store.getAll().onsuccess = event => {
        for (const row of event.target.result) {
          // Alternate scopes deliberately use identical session identifiers.
          const other = { ...row.page, session: { events: [
            { sequence: 1, item: { kind: 'assistant', payload: { content: 'Other scope secret' } } },
          ] } };
          store.put({ ...row, page: other, origin: 'https://another-cloud.example' });
          store.put({ ...row, page: other, user: '456' });
          if (corrupt) store.put({ ...row, page: { broken: true } });
        }
      };
      tx.oncomplete = () => { db.close(); resolve(); };
      tx.onerror = () => { db.close(); reject(tx.error); };
    };
  }), corrupt);
}

test('logout clears only its account and fences a delayed history response before the next login', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.histories.set(sessionA, { messages: [
    { task_id: 'one', kind: 'assistant_message', data: { content: 'Old account answer' }, created_at: 1 },
  ], generating: false });
  await cloud.install();
  await cloud.goto();
  await cloud.open();
  await expect.poll(async () => (await historyCacheRows(page)).length).toBe(1);
  await changeCacheRows(page, false);
  await cloud.open(sessionB);
  cloud.histories.set(sessionA, { messages: [
    { task_id: 'late', kind: 'assistant_message', data: { content: 'Late old-account answer' }, created_at: 2 },
  ], generating: false });
  let release;
  cloud.pauseHistory = new Promise(resolve => { release = resolve; });
  const delayedResponse = settledResponse(page, response => new URL(response.url()).pathname.endsWith(`${sessionA}/messages`));
  const delayed = page.waitForRequest(request => new URL(request.url()).pathname.endsWith(`${sessionA}/messages`));
  await cloud.open(sessionA);
  await delayed;
  const account = await openAccountSettings(page);
  await account.getByRole('button', { name: 'Sign out', exact: true }).click();
  await expect(account.getByRole('button', { name: 'Sign in', exact: true })).toBeVisible();
  await expect.poll(async () => (await historyCacheRows(page)).filter(row => row.origin === cloudOrigin && row.user === '123').length).toBe(0);
  release();
  expect((await delayedResponse).status()).toBe(200);
  cloud.pauseHistory = null;
  cloud.userId = '789';
  cloud.histories.set(sessionA, { messages: [
    { task_id: 'new', kind: 'assistant_message', data: { content: 'New account answer' }, created_at: 3 },
  ], generating: false });
  await account.getByRole('button', { name: 'Sign in', exact: true }).click();
  await cloud.open(sessionA);
  await expect(page.locator('#transcript')).toContainText('New account answer');
  await expect(page.locator('#transcript')).not.toContainText('Old account answer');
  await expect.poll(async () => (await historyCacheRows(page)).filter(row => row.user === '789').length).toBe(1);
  const rows = await historyCacheRows(page);
  expect(rows.filter(row => row.origin === cloudOrigin && row.user === '123')).toEqual([]);
  expect(rows.filter(row => row.origin !== cloudOrigin || row.user === '456')).toHaveLength(2);
  expect(JSON.stringify(rows)).not.toContain('ts_fixture');
});
