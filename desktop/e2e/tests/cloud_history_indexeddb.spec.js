import { test, expect } from './support/test.js';
import { CloudHarness, cloudOrigin, sessionA, sessionB } from './support/cloud_harness.js';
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

test('a delayed IndexedDB page can restore a conversation after its refresh fails', async ({ page }) => {
  const cloud = await offlineConversations(page);
  // Keep a competing transaction alive until the frontend starts its network request.
  await page.evaluate(() => new Promise((ready, reject) => {
    const open = indexedDB.open('seekmoon.cloud-history.v1');
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      const db = open.result;
      const tx = db.transaction('minimalPages', 'readwrite');
      const store = tx.objectStore('minimalPages');
      tx.oncomplete = () => db.close();
      tx.onabort = () => reject(tx.error);
      function hold() {
        ready();
        if (!window.releaseHistoryLock) store.get(0).onsuccess = hold;
      }
      store.get(0).onsuccess = hold;
    };
  }));
  await openWhileOffline(cloud);
  await page.evaluate(() => { window.releaseHistoryLock = true; });
  await expect(page.locator('#transcript')).toContainText('Saved reply A');
  await cloud.row(sessionB).click();
  await expect(page.locator('#transcript')).toContainText('Saved reply B');
});

test('an aborted IndexedDB read leaves other saved conversations available without reload', async ({ page }) => {
  const cloud = await offlineConversations(page);
  await page.evaluate(() => {
    const get = IDBObjectStore.prototype.get;
    IDBObjectStore.prototype.get = function (key) {
      const request = get.call(this, key);
      if (this.name === 'minimalPages' && this.transaction.mode === 'readonly') {
        IDBObjectStore.prototype.get = get;
        this.transaction.abort();
      }
      return request;
    };
  });
  await openWhileOffline(cloud);
  await cloud.row(sessionB).click();
  await expect(page.locator('#transcript')).toContainText('Saved reply B');
});
