///|
priv struct BrowserHistoryCache {
  cleanups : Map[String, @async.CondVar]
  mut epoch : Int32
  mut user : String?
  unpersisted_cleanup : Set[String]
  running : Array[(@indexeddb.Transaction, @protocol.CloudHistoryCacheAction)]
  deleted : Set[String]
}

///|
let indexed_history_store : BrowserHistoryCache = {
  cleanups: Map([]),
  epoch: 0,
  user: None,
  unpersisted_cleanup: Set([]),
  running: [],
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
fn BrowserHistoryCache::allows_access(
  self : BrowserHistoryCache,
  key : String,
) -> Bool {
  !self.deleted.contains(key) && self.cleanup_status(key) is Clear
}

///|
// A different tab can finish deleting while this one is still waiting for
// /messages. Remember the removal for this account epoch even after commit.
fn BrowserHistoryCache::listen_for_cleanup(self : BrowserHistoryCache) -> Unit {
  @dom.window()
  .as_event_target()
  .add_event_listener("storage", event => {
    let event = @js.Value::cast_from(event)
    guard self.user is Some(_) &&
      @interop.js_prop(event, "newValue") is Some(_) &&
      @interop.js_prop(event, "key") is Some(value) &&
      (@js.Cast::into(value) : String?) is Some(key) &&
      key.has_prefix(HistoryCleanupPrefix) else {
      return
    }
    self.deleted.insert(key)
  })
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
  action? : @protocol.CloudHistoryCacheAction,
  valid~ : () -> Bool,
  cleanup? : String,
  stores~ : Array[String],
  operation : (String, @indexeddb.ObjectStore) -> @indexeddb.Request raise @indexeddb.IndexedDBError,
) -> Array[Json] {
  if cleanup is Some(key) {
    guard !self.cleanups.contains(key) else { return [] }
    self.cleanups[key] = @async.CondVar::Cond()
    if @base_browser.local_storage_set(key, "1") is Err(_) {
      // Quota errors still allow us to fence this document.
      self.unpersisted_cleanup.insert(key)
    }
  }
  defer (if cleanup is Some(key) &&
    self.cleanups.remove_and_get(key) is Some(done) {
    done.broadcast()
  })
  guard valid() else { return [] }
  let read = action is Some(a) && history_cache_read(a)
  // A fresh response can queue behind its own slow read in IndexedDB.
  // Give ordinary writes the same budget so they can replace stale pages.
  let timeout = if cleanup is Some(_) {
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
    if cleanup is None && action is Some(a) {
      self.running.push((tx, a))
    }
    defer self.running.retain(entry => !physical_equal(entry.0, tx))
    errdefer abort_history_transaction(tx)
    let queries = stores.map(name => operation(name, tx.store(name)))
    tx.wait()
    if cleanup is Some(key) {
      if @base_browser.local_storage_remove(key) is Ok(_) {
        self.unpersisted_cleanup.remove(key)
      }
    }
    guard !read || valid() else { return [] }
    queries.map(query => query.result().unwrap_or(Json::null()))
  })
}

///|
fn State::cache_account_changed(self : State, previous : String?) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    guard !native_history_cache() && ios_history_cache() is None else { return }
    let cache = indexed_history_store
    if cache.epoch == 0 {
      cache.listen_for_cleanup()
    }
    for (tx, _) in cache.running {
      abort_history_transaction(tx)
    }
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
            valid=() => true,
            cleanup=history_cleanup_key(user),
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
  let session = match action {
    List | SaveTitles(_) => None
    Read(session~, ..) | Write(session~, ..) | Remove(session~) => Some(session)
  }
  let account_key = history_cleanup_key(user)
  let page_key = session.map(id => history_cleanup_key(user, session=id))
  if action is Remove(session~) {
    cache.deleted.insert(history_cleanup_key(user, session~))
    // Do not queue a deletion behind a slow catalog or the deleted page.
    for (tx, active) in cache.running {
      match active {
        List => abort_history_transaction(tx)
        Read(session=id, ..) | Write(session=id, ..) if id == session =>
          abort_history_transaction(tx)
        _ => ()
      }
    }
  } else if cache.cleanups.get(account_key) is Some(done) {
    // A returning account may still be clearing its previous login. Recheck
    // the epoch and the marker after the purge succeeds or fails.
    done.wait()
  }
  let stores = match action {
    Read(view=Minimal, ..) | Write(view=Minimal, ..) => ["minimalPages"]
    Read(view=Detail, ..) | Write(view=Detail, ..) => ["pages"]
    SaveTitles(_) => ["titles"]
    List => ["pages", "minimalPages", "titles"]
    Remove(_) => ["pages", "minimalPages", "catalog"]
  }
  let values = cache.access(
    stores~,
    action~,
    cleanup?=if action is Remove(_) { page_key } else { None },
    valid=() => {
      action is Remove(_) ||
      (
        current() &&
        cache.allows_access(account_key) &&
        page_key.map_or(true, key => cache.allows_access(key))
      )
    },
    (name, store) => {
      let key : @indexeddb.Key = Array([
        String(@cloud_client.cloud_origin),
        String(user),
        String(session.unwrap_or("")),
      ])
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
        Read(..) => store.get(key)
        SaveTitles(titles) =>
          store.put({
            "origin": @cloud_client.cloud_origin,
            "user": user,
            "titles": Json(titles),
          })
        Write(session~, page~, ..) =>
          store.put({
            "origin": @cloud_client.cloud_origin,
            "user": user,
            "session": session,
            "page": page.to_json(),
          })
        Remove(_) => store.delete(key)
      }
    },
  ) catch {
    _ => return Done
  }
  match action {
    List => {
      guard values is [details, minimal, metadata] else { return Entries([]) }
      let titles : Map[String, String] = match metadata {
        { "titles": titles, .. } =>
          @json.from_json(titles) catch {
            _ => Map([])
          }
        _ => Map([])
      }
      let entries : Map[String, @protocol.CloudHistoryCacheEntry] = Map([])
      for keys in [details, minimal] {
        if keys is Array(rows) {
          for row in rows {
            if row is [_, _, String(session)] {
              entries[session] = { session, title: titles.get(session), }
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
          [{ "page": page, .. }] =>
            Some(@json.from_json(page)) catch {
              _ => None
            }
          _ => None
        },
      )
    _ => Done
  }
}
