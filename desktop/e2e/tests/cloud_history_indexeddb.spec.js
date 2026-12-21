import { test, expect } from './support/test.js';
import { CloudHarness, cloudOrigin, sessionA, sessionB, settledResponse } from './support/cloud_harness.js';
import { historyCacheRows } from './support/cloud_history_cache.js';

async function offlineConversations(page) {
  const cloud = new CloudHarness(page);
  for (const [id, content] of [[sessionA, 'Saved reply A'], [sessionB, 'Saved reply B']]) {
    cloud.histories.set(id, {
      generating: false,
      messages: [{ task_id: id, kind: 'assistant_message', data: { content }, created_at: 1000 }],
    });
  }
  await cloud.install();
  await cloud.goto();
  await cloud.open(sessionA);
  await cloud.open(sessionB);
  await expect.poll(async () => (await historyCacheRows(page)).length).toBe(2);
  await page.route(url => url.origin === cloudOrigin && url.pathname.endsWith('/messages'),
    route => route.request().method() === 'GET' ? route.abort('failed') : route.fallback());
  await cloud.goto();
  return cloud;
}

async function openWhileOffline(cloud) {
  const failed = cloud.page.waitForEvent('requestfailed', request =>
    request.method() === 'GET' && new URL(request.url()).pathname.endsWith(`/${sessionA}/messages`));
  await cloud.row(sessionA).click();
  await failed;
}

async function expectOfflineB(cloud) {
  await cloud.row(sessionB).click();
  await expect(cloud.page.locator('#transcript')).toContainText('Saved reply B');
}

async function holdStore(page, storeName) {
  await page.evaluate(name => new Promise((ready, reject) => {
    const open = indexedDB.open('seekmoon.cloud-history.v1');
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      const db = open.result;
      const tx = db.transaction(name, 'readwrite');
      const store = tx.objectStore(name);
      tx.oncomplete = () => db.close();
      tx.onabort = () => reject(tx.error);
      function hold() {
        ready();
        if (!window.releaseHistoryLock) store.get(0).onsuccess = hold;
      }
      store.get(0).onsuccess = hold;
    };
  }), storeName);
}

test('a delayed IndexedDB page can restore a conversation after its refresh fails', async ({ page }) => {
  const cloud = await offlineConversations(page);
  await holdStore(page, 'minimalPages');
  await openWhileOffline(cloud);
  await page.evaluate(() => { window.releaseHistoryLock = true; });
  await expect(page.locator('#transcript')).toContainText('Saved reply A');
  await expectOfflineB(cloud);
});

async function abortOnce(page, operation) {
  await page.evaluate(([method, id]) => {
    const original = IDBObjectStore.prototype[method];
    IDBObjectStore.prototype[method] = function (key) {
      const request = original.call(this, key);
      if (this.name === 'minimalPages' && key[2] === id) {
        IDBObjectStore.prototype[method] = original;
        this.transaction.abort();
        window.historyAborted = true;
      }
      return request;
    };
  }, [operation, sessionA]);
}

test('an aborted IndexedDB read leaves other saved conversations available without reload', async ({ page }) => {
  const cloud = await offlineConversations(page);
  await abortOnce(page, 'get');
  await openWhileOffline(cloud);
  await page.waitForFunction(() => window.historyAborted);
  await expectOfflineB(cloud);
});

async function deleteA(cloud) {
  const row = cloud.rowContainer(sessionA);
  await row.hover();
  await row.locator('[id$=":actions-trigger"]').click();
  await cloud.page.getByTestId('destructive-action').click();
  await cloud.page.locator('#delete-chat-confirm').click();
  await expect(cloud.row(sessionA)).toHaveCount(0);
}

test('an interrupted local delete cannot restore a confirmed deletion on offline reload', async ({ page }) => {
  const cloud = await offlineConversations(page);
  // Another tab keeps the catalog read pending across navigation.
  const blocker = await page.context().newPage();
  const url = cloud.authOrigin + '/hold-history';
  await blocker.route(url, route => route.fulfill({ contentType: 'text/html', body: '<!doctype html>' }));
  await blocker.goto(url);
  await holdStore(blocker, 'titles');
  await cloud.goto();
  await deleteA(cloud);
  cloud.listStatus = 503;
  cloud.cached = false; // Do not wait for the deleted row in goto().
  await cloud.goto();
  await blocker.close();
  await expect(cloud.row(sessionB)).toBeVisible();
  await expect(cloud.row(sessionA)).toHaveCount(0);
  await expect.poll(async () => (await historyCacheRows(page)).map(row => row.session)).toEqual([sessionB]);
});

test('failed local deletion of A leaves B readable in the same document', async ({ page }) => {
  const cloud = await offlineConversations(page);
  await abortOnce(page, 'delete');
  await deleteA(cloud);
  await page.waitForFunction(() => window.historyAborted);
  await expectOfflineB(cloud);
});

test('a late history response cannot cache a conversation deleted in another tab', async ({ page }) => {
  const other = new CloudHarness(await page.context().newPage());
  await other.install();
  await other.goto();
  await other.open(sessionA);
  await expect.poll(async () => (await historyCacheRows(other.page)).length).toBe(1);

  const cloud = new CloudHarness(page);
  await cloud.install();
  await cloud.goto();
  let resume;
  cloud.pauseHistory = new Promise(resolve => { resume = resolve; });
  const requested = page.waitForRequest(request =>
    request.method() === 'GET' && new URL(request.url()).pathname.endsWith(`/${sessionA}/messages`));
  await cloud.row(sessionA).click();
  const request = await requested;
  await deleteA(other);
  await expect.poll(async () => (await historyCacheRows(page)).length).toBe(0);

  const finished = settledResponse(page, response => response.request() === request);
  resume();
  await finished;
  // The following write is ordered behind any write of the stale response.
  await cloud.open(sessionB);
  await expect.poll(async () => (await historyCacheRows(page)).map(row => row.session)).toEqual([sessionB]);
});
