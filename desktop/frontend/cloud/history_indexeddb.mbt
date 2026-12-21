///|
priv struct BrowserHistoryCache {
  mutex : @async.Mutex
  mut epoch : Int32
  mut user : String?
  mut cleanup_failed : Bool
  mut running : @indexeddb.Transaction?
  deleted : Map[String, Unit]
}

///|
let indexed_history_store : BrowserHistoryCache = {
  mutex: @async.Mutex(),
  epoch: 0,
  user: None,
  cleanup_failed: false,
  running: None,
  deleted: Map([]),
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
  write~ : Bool,
  valid~ : () -> Bool,
  cleanup~ : Bool = false,
  stores~ : Array[String],
  operation : (String, @indexeddb.ObjectStore) -> @indexeddb.Request raise @indexeddb.IndexedDBError,
) -> Array[Json] {
  self.mutex.acquire()
  defer self.mutex.release()
  guard valid() && (!self.cleanup_failed || cleanup) else { return [] }
  let timeout = if write {
    HistoryCacheWriteTimeoutMs
  } else {
    HistoryCacheReadTimeoutMs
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
    let tx = db.transaction(stores, if write { ReadWrite } else { ReadOnly })
    self.running = if cleanup { None } else { Some(tx) }
    defer {
      self.running = None
    }
    errdefer abort_history_transaction(tx)
    let queries = stores.map(name => operation(name, tx.store(name)))
    tx.wait()
    queries.map(query => query.result().unwrap_or(Json::null()))
  }) catch {
    _ => {
      // A failed delete or logout may leave stale data behind. Ordinary
      // storage failures only affect this operation, so the next read can retry.
      if cleanup && valid() {
        self.cleanup_failed = true
      }
      []
    }
  }
}

///|
fn State::cache_account_changed(self : State, previous : String?) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    guard !native_history_cache() && ios_history_cache() is None else { return }
    let cache = indexed_history_store
    if cache.running is Some(tx) {
      abort_history_transaction(tx)
    }
    cache.epoch = self.epoch
    cache.user = self.user_id
    cache.deleted.clear()
    if self.user_id is None && previous is Some(user) {
      @js.Promise::from_async(() => {
        ignore(
          cache.access(
            write=true,
            valid=() => true,
            cleanup=true,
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
    write=action is (Write(..) | Remove(_) | SaveTitles(_)),
    cleanup=action is Remove(_),
    valid=() => {
      current() &&
      (
        action is Remove(_) ||
        !session.map_or(false, id => cache.deleted.contains(id))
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
      Entries(entries.values().to_array())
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
