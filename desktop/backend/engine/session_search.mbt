///|
const DefaultSessionSearchLimit : Int32 = 100

///|
const MaxSessionSearchLimit : Int32 = 100

///|
fn is_excluded_chat_workspace(
  workspace : String,
  exclude_chat_root : String?,
) -> Bool {
  guard exclude_chat_root is Some(root) && !root.is_empty() else {
    return false
  }
  let prefix = if root.has_suffix("/") { root } else { root + "/" }
  workspace == root || workspace.has_prefix(prefix)
}

///|
fn session_hit_key(
  workspace : String,
  archived : Bool,
  session : String,
) -> String {
  "\{workspace}\u{0}\{archived}\u{0}\{session}"
}

///|
fn store_scope_key(workspace : String, archived : Bool) -> String {
  "\{workspace}\u{0}\{archived}"
}

///|
/// Read a single matched session's durable title and mtime on demand when
/// `include_titles` is false so body-only searches skip listing every session
/// directory in every workspace.
async fn read_body_hit_metadata(
  store : @store.SessionStore?,
  session : String,
) -> (String, Double?) {
  guard store is Some(store) else { return ("", None) }
  let id = @agent_session.SessionId(session)
  let path = store.session_file(id) catch { _ => return ("", None) }
  let (title, stamp) = session_title_and_stamp(store, id, path~) catch {
    _ => ("", Some(file_stamp(@fs.mtime(path))) catch { _ => None })
  }
  (title, stamp.map(stamp_to_ms))
}

///|
/// Search durable titles (when `include_titles` is omitted or `true`) and
/// (when a `MoonxProvider` is supplied) persisted user and assistant message
/// bodies on this host. Store failures are reported in `errors` and
/// `cli/rg`/toolchain failures in `body_error` alongside any usable matches
/// rather than collapsing into an empty result.
pub async fn search_sessions(
  manager : EngineManager,
  payload : @protocol.SessionSearchPayload,
  moonx? : @moonbit.MoonxProvider,
  exclude_chat_root? : String,
) -> @protocol.SessionSearchReply {
  let generation = payload.generation.unwrap_or(0)
  let trimmed = payload.query.trim().to_owned()
  let lower_query = trimmed.to_lower()
  guard !trimmed.is_empty() else {
    return {
      hits: [],
      errors: [],
      has_more: false,
      generation,
      cancelled: false,
      body_error: None,
    }
  }
  let include_titles = payload.include_titles.unwrap_or(true)
  let limit = payload.limit
    .unwrap_or(DefaultSessionSearchLimit)
    .max(1)
    .min(MaxSessionSearchLimit)
  let workspaces = manager.workspaces
    .registered()
    .filter(workspace => {
      !is_excluded_chat_workspace(workspace.resource_path(), exclude_chat_root)
    })
  let hits_by_key : Map[String, @protocol.SessionSearchHit] = Map([])
  let metadata : Map[String, (String, Double?)] = Map([])
  let stores_by_scope : Map[String, @store.SessionStore] = Map([])
  let body_stores : Array[@search.SessionSearchStore] = []
  let errors : Array[String] = []
  for
    archived in (if payload.include_archived { [false, true] } else { [false] }) {
    for workspace in workspaces {
      let base_root = @workspaces.store_root(workspace)
      let store_root = if archived {
        @session_store.archived_root(base_root)
      } else {
        base_root
      }
      let workspace_path = workspace.resource_path()
      stores_by_scope[store_scope_key(workspace_path, archived)] = SessionStore(
        store_root.to_string(),
      )
      body_stores.push({
        workspace: workspace_path,
        sessions_dir: store_root.join("sessions"),
        archived,
      })
      if !include_titles {
        continue
      }
      let group = session_group(
        workspace,
        store_root,
        models=false,
        artifacts=false,
      )
      if !group.error.is_empty() {
        errors.push("\{group.workspace}: \{group.error}")
        continue
      }
      for entry in group.sessions {
        let title = entry.title.unwrap_or("")
        let key = session_hit_key(group.workspace, archived, entry.id)
        metadata[key] = (title, entry.updated_at_ms)
        if title.to_lower().contains(lower_query) {
          hits_by_key[key] = {
            session: entry.id,
            workspace: group.workspace,
            title,
            archived,
            updated_at_ms: entry.updated_at_ms,
            title_matched: true,
            excerpt: None,
          }
        }
      }
    }
  }
  let mut body_has_more = false
  let mut body_error : @protocol.SessionSearchError? = None
  if moonx is Some(provider) {
    let body_result = @search.search_session_bodies(
      provider,
      body_stores,
      query=trimmed,
      max_sessions=(limit * 2).max(DefaultSessionSearchLimit),
    )
    body_has_more = body_result.has_more
    body_error = body_result.error
    for body_hit in body_result.hits {
      let key = session_hit_key(
        body_hit.workspace,
        body_hit.archived,
        body_hit.session,
      )
      match hits_by_key.get(key) {
        Some(existing) =>
          hits_by_key[key] = { ..existing, excerpt: Some(body_hit.excerpt), }
        None => {
          let (title, updated_at_ms) = match metadata.get(key) {
            Some(entry) => entry
            None =>
              if include_titles {
                ("", None)
              } else {
                read_body_hit_metadata(
                  stores_by_scope.get(
                    store_scope_key(body_hit.workspace, body_hit.archived),
                  ),
                  body_hit.session,
                )
              }
          }
          hits_by_key[key] = {
            session: body_hit.session,
            workspace: body_hit.workspace,
            title,
            archived: body_hit.archived,
            updated_at_ms,
            title_matched: false,
            excerpt: Some(body_hit.excerpt),
          }
        }
      }
    }
  }
  let hits : Array[@protocol.SessionSearchHit] = []
  for _, hit in hits_by_key {
    hits.push(hit)
  }
  hits.sort_by((a, b) => {
    let order = b.updated_at_ms
      .unwrap_or(0)
      .compare(a.updated_at_ms.unwrap_or(0))
    if order != 0 {
      order
    } else {
      let workspace = a.workspace.compare(b.workspace)
      if workspace != 0 {
        workspace
      } else {
        let archived = a.archived.compare(b.archived)
        if archived != 0 {
          archived
        } else {
          a.session.compare(b.session)
        }
      }
    }
  })
  {
    hits: hits[:hits.length().min(limit)].to_owned(),
    errors,
    has_more: hits.length() > limit || body_has_more,
    generation,
    cancelled: false,
    body_error,
  }
}
