// Installed only in the local account document. Its first-party storage survives
// recreation of the packaged console, whose webarchive has isolated storage.
(() => {
    const accountKey = 'seekmoon.account.v1';
    const databaseName = user => 'seekmoon.ios.cloud-history.v1.' + user;
    const done = {kind: 'done'};

    function open(user) {
        return new Promise((resolve, reject) => {
            const request = indexedDB.open(databaseName(user), 1);
            request.onupgradeneeded = () => {
                request.result.createObjectStore('pages');
                request.result.createObjectStore('metadata');
            };
            request.onsuccess = () => resolve(request.result);
            request.onerror = () => reject(request.error);
        });
    }

    window.consoleHistoryCache = async request => {
        const account = JSON.parse(localStorage.getItem(accountKey));
        if (!account?.user?.user_id || !account.token || account.token !== request.token) return done;
        const user = account.user.user_id;
        const current = () => JSON.parse(localStorage.getItem(accountKey))?.token === request.token;
        const {action, session, view} = request;
        const db = await open(user);
        try {
            if (!current()) return done;
            const readOnly = action === 'list' || action === 'read';
            const tx = db.transaction(['pages', 'metadata'], readOnly ? 'readonly' : 'readwrite');
            const pages = tx.objectStore('pages');
            const metadata = tx.objectStore('metadata');
            let result = () => done;
            switch (action) {
            case 'list': {
                const keys = pages.getAllKeys();
                const titles = metadata.get('titles');
                const locations = metadata.get('locations');
                result = () => {
                    const sessions = new Set(keys.result.map(([id]) => id));
                    return {kind: 'entries', entries: Array.from(sessions, session => ({
                        session, title: Object.hasOwn(titles.result ?? {}, session) ? titles.result[session] : null,
                        location: Object.hasOwn(locations.result ?? {}, session) ? locations.result[session] : null
                    }))};
                };
                break;
            }
            case 'read': {
                const read = pages.get([session, view]);
                result = () => ({kind: 'page', page: read.result ?? null});
                break;
            }
            case 'write': {
                // A response that arrives after this session was deleted must
                // not put the transcript back into the offline catalog.
                const removed = metadata.get(['removed', session]);
                removed.onsuccess = () => { if (!removed.result) pages.put(request.page, [session, view]); };
                break;
            }
            case 'remove':
                pages.delete([session, 'minimal']);
                pages.delete([session, 'detail']);
                metadata.put(true, ['removed', session]);
                break;
            case 'save_titles':
                metadata.put(request.titles, 'titles');
                metadata.put(request.locations ?? {}, 'locations');
                break;
            }
            await new Promise((resolve, reject) => {
                tx.oncomplete = resolve;
                tx.onabort = () => reject(tx.error);
            });
            return current() ? result() : done;
        } finally {
            db.close();
        }
    };

    window.consoleClearHistory = user => {
        if (user) indexedDB.deleteDatabase(databaseName(user));
    };
})();
