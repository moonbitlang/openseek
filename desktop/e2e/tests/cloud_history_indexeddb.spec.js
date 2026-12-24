import { test, expect } from './support/test.js';
import { CloudHarness, cloudOrigin, sessionA, sessionB, settledResponse } from './support/cloud_harness.js';
import { historyCacheRows } from './support/cloud_history_cache.js';

async function savedConversations(page) {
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
  return cloud;
}

async function offlineConversations(page) {
  const cloud = await savedConversations(page);
  await page.route(url => url.origin === cloudOrigin && url.pathname.endsWith('/messages'),
    route => route.request().method() === 'GET' ? route.abort('failed') : route.fallback());
  await cloud.goto();
  return cloud;
}

function isHistoryRequestA(request) {
  return request.method() === 'GET' && new URL(request.url()).pathname.endsWith(`/${sessionA}/messages`);
}

async function expectOnlyBStored(page) {
  await expect.poll(async () => (await historyCacheRows(page)).map(row => row.session)).toEqual([sessionB]);
}

async function openWhileOffline(cloud) {
  const failed = cloud.page.waitForEvent('requestfailed', isHistoryRequestA);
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

async function scheduleStoreRelease(page) {
  await page.evaluate(() => {
    setTimeout(() => { window.releaseHistoryLock = true; }, 1600);
  });
}

test('a delayed IndexedDB page can restore a conversation after its refresh fails', async ({ page }) => {
  const cloud = await offlineConversations(page);
  await holdStore(page, 'minimalPages');
  await openWhileOffline(cloud);
  await page.evaluate(() => { window.releaseHistoryLock = true; });
  await expect(page.locator('#transcript')).toContainText('Saved reply A');
  await expectOfflineB(cloud);
});

test('an online refresh replaces the saved page even when its write queues behind the read', async ({ page }) => {
  const cloud = await savedConversations(page);
  cloud.histories.get(sessionA).messages[0].data.content = 'Fresh reply A';
  await cloud.goto();
  await holdStore(page, 'minimalPages');
  await cloud.row(sessionA).click();
  await expect(page.locator('#transcript')).toContainText('Fresh reply A');
  // Keep the store busy past the old one-second write deadline.
  await scheduleStoreRelease(page);
  await expect.poll(async () => {
    const rows = await historyCacheRows(page);
    return rows.find(row => row.session === sessionA)?.page.messages[0]?.data.content;
  }).toBe('Fresh reply A');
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
  await cloud.row(sessionA).hover();
  await cloud.page.locator(`[id="conversation:cloud.live:${cloud.userId}:${sessionA}::actions-trigger"]`).click();
  await cloud.page.getByTestId('destructive-action').click();
  await cloud.page.locator('#delete-chat-confirm').click();
  await expect(cloud.row(sessionA)).toHaveCount(0);
}

async function reloadWithBlockedCatalog(cloud) {
  // Another tab keeps the catalog read pending across navigation.
  const blocker = await cloud.page.context().newPage();
  const url = cloud.authOrigin + '/hold-history';
  await blocker.route(url, route => route.fulfill({ contentType: 'text/html', body: '<!doctype html>' }));
  await blocker.goto(url);
  await holdStore(blocker, 'titles');
  await cloud.goto();
  return blocker;
}

test('saved messages open offline while the title catalog is blocked', async ({ page }) => {
  const cloud = await offlineConversations(page);
  const blocker = await reloadWithBlockedCatalog(cloud);
  await expectOfflineB(cloud);
  await blocker.close();
});

async function reloadOfflineAfterDelete(cloud) {
  cloud.listStatus = 503;
  cloud.cached = false; // Do not wait for the deleted row in goto().
  await cloud.goto();
}

async function expectOnlyBListed(cloud) {
  await expect(cloud.row(sessionB)).toBeVisible();
  await expect(cloud.row(sessionA)).toHaveCount(0);
}

test('an interrupted local delete cannot restore a confirmed deletion on offline reload', async ({ page }) => {
  const cloud = await offlineConversations(page);
  const blocker = await reloadWithBlockedCatalog(cloud);
  await deleteA(cloud);
  await reloadOfflineAfterDelete(cloud);
  await blocker.close();
  await expectOnlyBListed(cloud);
  await expectOnlyBStored(page);
});

test('failed local deletion of A leaves B readable in the same document', async ({ page }) => {
  const cloud = await offlineConversations(page);
  await abortOnce(page, 'delete');
  await deleteA(cloud);
  await page.waitForFunction(() => window.historyAborted);
  await expectOfflineB(cloud);
});

for (const full of [false, true]) {
  test(`a late response cannot restore a conversation deleted in another tab (storage full: ${full})`, async ({ page }) => {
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
    const requested = page.waitForRequest(isHistoryRequestA);
    await cloud.row(sessionA).click();
    const request = await requested;
    if (full) {
      await holdStore(page, 'minimalPages');
      await other.page.evaluate(() => {
        const set = Storage.prototype.setItem;
        Storage.prototype.setItem = function (key, value) {
          if (key.startsWith('seekmoon.cloud-history.cleanup.')) {
            throw new DOMException('Storage is full', 'QuotaExceededError');
          }
          return set.call(this, key, value);
        };
      });
    }
    await deleteA(other);
    if (full) {
      // Keep the delete queued past the short cleanup deadline without a durable marker.
      await scheduleStoreRelease(page);
    }
    await expect.poll(async () => (await historyCacheRows(page)).length).toBe(0);
    const finished = settledResponse(page, response => response.request() === request);
    resume();
    await finished;
    await expect(cloud.row(sessionA)).toHaveCount(0);
    await cloud.open(sessionB);
    await expectOnlyBStored(page);
    await reloadOfflineAfterDelete(other);
    await expectOnlyBListed(other);
  });
}

test('offline search and reopen distinguish a worktree from the main folder in one project', async ({ page }) => {
  const cloud = new CloudHarness(page);
  cloud.projects = [{ id: 'website', name: 'Website' }];
  cloud.sessionSettings.set(sessionA, { project_id: 'website' });
  cloud.sessionSettings.set(sessionB, { project_id: 'website', worktree_id: 'wt-1' });
  for (const id of [sessionA, sessionB]) cloud.titles.set(id, 'Update layout');
  await cloud.install();
  await cloud.goto();
  await cloud.open(sessionA);
  await cloud.open(sessionB);
  await expect.poll(async () => (await historyCacheRows(page)).length).toBe(2);

  cloud.listOffline = true;
  await cloud.goto();
  await page.locator('#session-search-input').fill('layout');
  await expect(cloud.row(sessionA)).toBeVisible();
  await expect(cloud.row(sessionA)).not.toContainText('wt-1');
  await expect(cloud.row(sessionB)).toContainText('wt-1');
  await cloud.open(sessionB);
  await expect(page.getByRole('heading').filter({ hasText: 'wt-1' })).toBeVisible();
});
