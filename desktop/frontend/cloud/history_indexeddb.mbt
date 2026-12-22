///|
priv enum HistoryAccess {
  ReadCatalog
  ReadPage(String)
  WriteTitles
  WritePage(String)
  Cleanup(String)
}

///|
priv struct BrowserHistoryCache {
  cleanups : Map[String, @async.CondVar]
  mut epoch : Int32
  mut user : String?
  unpersisted_cleanup : Set[String]
  running : Array[(@indexeddb.Transaction, HistoryAccess)]
  mut notify_cleanup : (String) -> Unit
  deleted : Set[String]
}

///|
let indexed_history_store : BrowserHistoryCache = {
  cleanups: Map([]),
  epoch: 0,
  user: None,
  unpersisted_cleanup: Set([]),
  running: [],
  notify_cleanup: _ => (),
  deleted: Set([]),
}

///|
const HistoryCleanupPrefix = "seekmoon.cloud-history.cleanup.v1."

///|
// Record a confirmed removal before waiting for IndexedDB. A navigation can
// otherwise discard the queued delete and expose the old page on the next load.
fn history_cleanup_key(user : String, session? : String) -> String {
  let scope : Json = [
    @cloud_client.cloud_origin,
    user,
    session.map_or(Json::null(), id => Json(id)),
  ]
  HistoryCleanupPrefix + scope.stringify()
}

///|
priv enum CleanupStatus {
  Clear
  CleanupPending
  Unavailable
}

///|
// A failed lookup authorizes neither reading a page nor purging it.
fn BrowserHistoryCache::cleanup_status(
  self : BrowserHistoryCache,
  key : String,
) -> CleanupStatus {
  if self.unpersisted_cleanup.contains(key) {
    return CleanupPending
  }
  match @base_browser.local_storage_get(key) {
    Ok(None) => Clear
    Ok(Some(_)) => CleanupPending
    Err(_) => Unavailable
  }
}

///|
priv suberror CleanupLookupError {
  CleanupLookupError
}

///|
fn BrowserHistoryCache::allows_access(
  self : BrowserHistoryCache,
  key : String,
) -> Bool raise CleanupLookupError {
  guard !self.deleted.contains(key) else { return false }
  match self.cleanup_status(key) {
    Clear => true
    CleanupPending => false
    Unavailable => raise CleanupLookupError
  }
}

///|
// Install once per document. A failed localStorage write emits no storage
// event, so use a separate channel to reach the other live tabs in that case.
// language = javascript
extern "js" fn listen_for_history_cleanup(
  prefix : String,
  receive : (String) -> Unit,
) -> (String) -> Unit =
  #| (prefix, receive) => {
  #|   const accept = key => {
  #|     if (typeof key === "string") receive(key);
  #|   };
  #|   window.addEventListener("storage", event => {
  #|     if (event.newValue !== null) accept(event.key);
  #|   });
  #|   if (typeof BroadcastChannel === "undefined") return () => {};
  #|   let channel;
  #|   try {
  #|     channel = new BroadcastChannel(prefix);
  #|   } catch (error) {
  #|     if (error.name === "SecurityError") return () => {};
  #|     throw error;
  #|   }
  #|   channel.onmessage = event => accept(event.data);
  #|   return key => channel.postMessage(key);
  #| }

///|
fn BrowserHistoryCache::receive_cleanup(
  self : BrowserHistoryCache,
  key : String,
  on_delete : (String) -> Unit,
) -> Unit {
  guard self.user is Some(user) &&
    key.strip_prefix(HistoryCleanupPrefix) is Some(raw) else {
    return
  }
  let scope = @json.parse(raw.to_owned()) catch { _ => return }
  guard scope is [String(origin), String(account), session] &&
    origin == @cloud_client.cloud_origin &&
    account == user else {
    return
  }
  match session {
    String(id) => {
      self.invalidate_page(key)
      on_delete(id)
    }
    Null => {
      self.deleted.insert(key)
      self.abort_running(_ => true)
    }
    _ => ()
  }
}

///|
// A write may already be queued behind deletion in another tab.
fn BrowserHistoryCache::invalidate_page(
  self : BrowserHistoryCache,
  key : String,
) -> Unit {
  self.deleted.insert(key)
  self.abort_running(active => {
    match active {
      ReadPage(page) | WritePage(page) => page == key
      _ => false
    }
  })
}

///|
// Only ordinary transactions are tracked. A cleanup must survive sign-out.
fn BrowserHistoryCache::abort_running(
  self : BrowserHistoryCache,
  matches : (HistoryAccess) -> Bool,
) -> Unit {
  for (tx, active) in self.running {
    if matches(active) {
      abort_history_transaction(tx)
    }
  }
}

///|
fn abort_history_transaction(tx : @indexeddb.Transaction) -> Unit {
  tx.abort() catch {
    _ => ()
  }
}

///|
/// IndexedDB orders conflicting transactions. Only one cleanup per key owns
/// the marker, so a duplicate cannot clear it while deletion is still pending.
async fn BrowserHistoryCache::access(
  self : BrowserHistoryCache,
  access : HistoryAccess,
  valid~ : () -> Bool raise CleanupLookupError,
  stores~ : Array[String],
  operation : (String, @indexeddb.ObjectStore) -> @indexeddb.Request raise @indexeddb.IndexedDBError,
) -> Array[Json?] {
  if access is Cleanup(key) {
    guard !self.cleanups.contains(key) else { return [] }
    self.cleanups[key] = @async.CondVar::Cond()
    if @base_browser.local_storage_set(key, "1") is Err(_) {
      self.unpersisted_cleanup.insert(key)
      (self.notify_cleanup)(key)
    }
  }
  defer (if access is Cleanup(key) &&
    self.cleanups.remove_and_get(key) is Some(done) {
    done.broadcast()
  })
  guard valid() else { return [] }
  let read = access is (ReadCatalog | ReadPage(_))
  // A fresh response can queue behind its own slow read in IndexedDB.
  // Give ordinary writes the same budget so they can replace stale pages.
  // Without a durable marker, a new tab relies on the queued deletion
  // completing. Give it the same budget as the writes ahead of it.
  let timeout = if access is Cleanup(key) &&
    !self.unpersisted_cleanup.contains(key) {
    HistoryCacheShortTimeoutMs
  } else {
    HistoryCacheTimeoutMs
  }
  @async.with_timeout(timeout, () => {
    let db = @indexeddb.open("seekmoon.cloud-history.v1", 4, upgrade=(
      db,
      _,
      previous,
    ) => {
      let stores : Array[String] = []
      if previous < 3 {
        stores.push("catalog")
      }
      ignore(db.create_store("titles", key_path=Fields(["origin", "user"])))
      if previous == 0 {
        stores.push("pages")
      }
      if previous < 2 {
        stores.push("minimalPages")
      }
      for name in stores {
        let store = db.create_store(
          name,
          key_path=Fields(["origin", "user", "session"]),
        )
        ignore(store.create_index("account", Fields(["origin", "user"])))
      }
    })
    defer db.close()
    // A delete or sign-out can supersede this operation during open().
    guard valid() else { return [] }
    let tx = db.transaction(stores, if read { ReadOnly } else { ReadWrite })
    if !(access is Cleanup(_)) {
      self.running.push((tx, access))
    }
    defer self.running.retain(entry => !physical_equal(entry.0, tx))
    errdefer abort_history_transaction(tx)
    let queries = stores.map(name => operation(name, tx.store(name)))
    tx.wait()
    if access is Cleanup(key) {
      if @base_browser.local_storage_remove(key) is Ok(_) {
        self.unpersisted_cleanup.remove(key)
      }
    }
    guard !read || valid() else { return [] }
    queries.map(query => query.result())
  })
}

///|
fn State::cache_account_changed(
  self : State,
  previous : String?,
  emit : @cmd.Emit[Msg],
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    guard !native_history_cache() && ios_history_cache() is None else { return }
    let cache = indexed_history_store
    if cache.epoch == 0 {
      cache.notify_cleanup = listen_for_history_cleanup(HistoryCleanupPrefix, key => {
        cache.receive_cleanup(key, id => {
          scheduler.add(emit(DeletedInAnotherTab(cache.epoch, id)))
        })
      })
    }
    cache.abort_running(_ => true)
    cache.epoch = self.epoch
    cache.user = self.user_id
    cache.deleted.clear()
    // Retry an interrupted sign-out before this account can read its cache.
    let purge = match self.user_id {
      None => previous
      Some(user) =>
        if cache.cleanup_status(history_cleanup_key(user)) is CleanupPending {
          Some(user)
        } else {
          None
        }
    }
    if purge is Some(user) {
      @js.Promise::from_async(() => {
        ignore(
          cache.access(
            Cleanup(history_cleanup_key(user)),
            valid=() => true,
            stores=["pages", "minimalPages", "catalog", "titles"],
            (name, store) => {
              if name == "titles" {
                return store.delete(
                  Array([String(@cloud_client.cloud_origin), String(user)]),
                )
              }
              store
              .index("account")
              .delete_all(
                key=Array([String(@cloud_client.cloud_origin), String(user)]),
              )
            },
          ) catch {
            // Keep the marker so the next sign-in can retry the purge.
            _ => return
          },
        )
      })
      |> ignore
    }
  })
}

///|
async fn State::indexed_history_cache(
  self : State,
  action : @protocol.CloudHistoryCacheAction,
) -> @protocol.CloudHistoryCacheReply {
  guard self.user_id is Some(user) else { return Done }
  let cache = indexed_history_store
  fn current() {
    cache.epoch == self.epoch && cache.user == Some(user)
  }
  guard current() else { return Done }
  let account_key = history_cleanup_key(user)
  let (access, stores) : (HistoryAccess, Array[String]) = match action {
    List => (ReadCatalog, ["pages", "minimalPages", "titles"])
    SaveTitles(_, ..) => (WriteTitles, ["titles"])
    Read(session~, view~) | Write(session~, view~, ..) => {
      let key = history_cleanup_key(user, session~)
      let store = match view {
        Minimal => "minimalPages"
        Detail => "pages"
      }
      (if action is Read(..) { ReadPage(key) } else { WritePage(key) }, [store])
    }
    Remove(session~) =>
      (
        Cleanup(history_cleanup_key(user, session~)),
        ["pages", "minimalPages", "catalog"],
      )
  }
  if access is Cleanup(key) {
    cache.invalidate_page(key)
    // Do not queue a local deletion behind a slow catalog.
    cache.abort_running(active => active is ReadCatalog)
  } else if cache.cleanups.get(account_key) is Some(done) {
    // A returning account may still be clearing its previous login. Recheck
    // the epoch and the marker after the purge succeeds or fails.
    done.wait()
  }
  let values = cache.access(
    access,
    stores~,
    valid=() => {
      if access is Cleanup(_) {
        return true
      }
      guard current() && cache.allows_access(account_key) else { return false }
      match access {
        ReadPage(key) | WritePage(key) => cache.allows_access(key)
        _ => true
      }
    },
    (name, store) => {
      fn page_key(session : String) -> @indexeddb.Key {
        Array([
          String(@cloud_client.cloud_origin),
          String(user),
          String(session),
        ])
      }
      match action {
        List => {
          let account : @indexeddb.Key = Array([
            String(@cloud_client.cloud_origin),
            String(user),
          ])
          if name == "titles" {
            store.get(account)
          } else {
            store.index("account").get_all_keys(account)
          }
        }
        Read(session~, ..) => store.get(page_key(session))
        SaveTitles(titles, locations~) =>
          store.put({
            "origin": @cloud_client.cloud_origin,
            "user": user,
            "titles": Json(titles),
            "locations": Json(locations),
          })
        Write(session~, page~, ..) =>
          store.put({
            "origin": @cloud_client.cloud_origin,
            "user": user,
            "session": session,
            "page": page.to_json(),
          })
        Remove(session~) => store.delete(page_key(session))
      }
    },
  ) catch {
    _ => return Done
  }
  match action {
    List => {
      guard values is [Some(details), Some(minimal), metadata] else {
        return Entries([])
      }
      let titles : Map[String, String] = match metadata {
        Some({ "titles": titles, .. }) =>
          @json.from_json(titles) catch {
            _ => Map([])
          }
        _ => Map([])
      }
      let locations : Map[String, @protocol.CloudHistoryLocation] = match
        metadata {
        Some({ "locations": locations, .. }) =>
          @json.from_json(locations) catch {
            _ => Map([])
          }
        _ => Map([])
      }
      let entries : Map[String, @protocol.CloudHistoryCacheEntry] = Map([])
      for keys in [details, minimal] {
        if keys is Array(rows) {
          for row in rows {
            if row is [_, _, String(session)] {
              entries[session] = {
                session,
                title: titles.get(session),
                location: locations.get(session),
              }
            }
          }
        }
      }
      // Retry interrupted removals without delaying the other offline rows.
      Entries(
        entries
        .values()
        .filter(entry => {
          let session = entry.session
          let key = history_cleanup_key(user, session~)
          match cache.cleanup_status(key) {
            Clear => !cache.deleted.contains(key)
            Unavailable => false
            CleanupPending => {
              @js.Promise::from_async(() => {
                ignore(self.indexed_history_cache(Remove(session~)))
              })
              |> ignore
              false
            }
          }
        })
        .to_array(),
      )
    }
    Read(..) =>
      Page(
        match values {
          [Some({ "page": page, .. })] =>
            Some(@json.from_json(page)) catch {
              _ => None
            }
          _ => None
        },
      )
    _ => Done
  }
}
