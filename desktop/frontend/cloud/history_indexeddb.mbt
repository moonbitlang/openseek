///|
priv struct BrowserHistoryCache {
  mutex : @async.Mutex
  mut epoch : Int32
  mut user : String?
  pending_cleanup : Set[String]
  mut running : (@indexeddb.Transaction, @protocol.CloudHistoryCacheAction)?
  deleted : Map[String, Unit]
}

///|
let indexed_history_store : BrowserHistoryCache = {
  mutex: @async.Mutex(),
  epoch: 0,
  user: None,
  pending_cleanup: Set([]),
  running: None,
  deleted: Map([]),
}

///|
// Record a confirmed removal before waiting for IndexedDB. A navigation can
// otherwise discard the queued delete and expose the old page on the next load.
fn history_cleanup_key(user : String, session? : String) -> String {
  let scope : Json = [
    @cloud_client.cloud_origin,
    user,
    session.map_or(Json::null(), id => Json(id)),
  ]
  "seekmoon.cloud-history.cleanup.v1." + scope.stringify()
}

///|
fn BrowserHistoryCache::pending(
  self : BrowserHistoryCache,
  key : String,
) -> Bool {
  self.pending_cleanup.contains(key) ||
  @base_browser.local_storage_get(key) is Ok(Some(_))
}

///|
fn abort_history_transaction(tx : @indexeddb.Transaction) -> Unit {
  tx.abort() catch {
    _ => ()
  }
}

///|
/// Keep every transaction ordered with logout cleanup. The epoch and deletion
/// checks run again after opening IndexedDB, before any pages can be written.
async fn BrowserHistoryCache::access(
  self : BrowserHistoryCache,
  action? : @protocol.CloudHistoryCacheAction,
  valid~ : () -> Bool,
  cleanup? : String,
  stores~ : Array[String],
  operation : (String, @indexeddb.ObjectStore) -> @indexeddb.Request raise @indexeddb.IndexedDBError,
) -> Array[Json] {
  if cleanup is Some(key) {
    self.pending_cleanup.insert(key)
    @base_browser.local_storage_set(key, "1") |> ignore
  }
  self.mutex.acquire()
  defer self.mutex.release()
  guard valid() else { return [] }
  let read = action is Some(a) && history_cache_read(a)
  let timeout = if read {
    HistoryCacheReadTimeoutMs
  } else {
    HistoryCacheWriteTimeoutMs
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
    guard valid() else { return [] }
    let tx = db.transaction(stores, if read { ReadOnly } else { ReadWrite })
    self.running = if cleanup is None { action.map(a => (tx, a)) } else { None }
    defer {
      self.running = None
    }
    errdefer abort_history_transaction(tx)
    let queries = stores.map(name => operation(name, tx.store(name)))
    tx.wait()
    if cleanup is Some(key) {
      self.pending_cleanup.remove(key)
      @base_browser.local_storage_remove(key) |> ignore
    }
    queries.map(query => query.result().unwrap_or(Json::null()))
  }) catch {
    _ => []
  }
}

///|
fn State::cache_account_changed(self : State, previous : String?) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    guard !native_history_cache() && ios_history_cache() is None else { return }
    let cache = indexed_history_store
    if cache.running is Some((tx, _)) {
      abort_history_transaction(tx)
    }
    cache.epoch = self.epoch
    cache.user = self.user_id
    cache.deleted.clear()
    // Retry an interrupted sign-out before this account can read its cache.
    let purge = match self.user_id {
      None => previous
      Some(user) =>
        if cache.pending(history_cleanup_key(user)) {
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
          ),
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
  if action is Remove(session~) {
    cache.deleted[session] = ()
    // Do not queue a deletion behind a slow catalog or the deleted page.
    match cache.running {
      Some((tx, List)) => abort_history_transaction(tx)
      Some((tx, Read(session=id, ..))) if id == session =>
        abort_history_transaction(tx)
      _ => ()
    }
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
    cleanup?=if action is Remove(session~) {
      Some(history_cleanup_key(user, session~))
    } else {
      None
    },
    valid=() => {
      action is Remove(_) ||
      (
        current() &&
        !cache.pending(history_cleanup_key(user)) &&
        !session.map_or(false, id => {
          cache.deleted.contains(id) ||
          cache.pending(history_cleanup_key(user, session=id))
        })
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
          if cache.pending(history_cleanup_key(user, session~)) {
            @js.Promise::from_async(() => {
              ignore(self.indexed_history_cache(Remove(session~)))
            })
            |> ignore
            false
          } else {
            !cache.deleted.contains(session)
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
