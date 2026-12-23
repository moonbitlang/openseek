///|
const HistoryCacheShortTimeoutMs = 1000

///|
// Allow the refresh to proceed without a validator after this delay.
const HistoryRefreshDelayMs = 1000

///|
// Allow a slow cache to finish after the network refresh starts.
const HistoryCacheTimeoutMs = 15000

///|
fn History::cache_page(self : History) -> @protocol.CloudHistoryCachePage {
  {
    session: self.session,
    messages: self.messages.map(record => {
      "task_id": record.task_id,
      "kind": record.kind,
      "data": record.data,
      "created_at": record.created_at,
      "engine_sequence": record.engine_sequence.map_or(Json::null(), value => {
        Json(value)
      }),
    }),
    prediction: self.prediction,
    offset: self.offset,
    etag: self.etag,
  }
}

///|
fn cached_history(page : @protocol.CloudHistoryCachePage) -> History? {
  let fields : Map[String, Json] = {
    "session": page.session.to_json(),
    "messages": Json(page.messages),
    "generating": Json(false),
  }
  if page.offset is Some(offset) {
    fields["page"] = { "offset": offset }
  }
  let history = decode_history(Json(fields)) catch { _ => return None }
  Some({ ..history, etag: page.etag, prediction: page.prediction, })
}

///|
fn native_history_cache() -> Bool {
  @interop.openseek_api().map_or(false, api => {
    @interop.js_prop(api, @commands.cloud_history_cache.name()) is Some(_)
  })
}

///|
fn ios_history_cache() -> @js.Value? {
  guard @interop.js_prop(@js.globalThis, "webkit") is Some(webkit) &&
    @interop.js_prop(webkit, "messageHandlers") is Some(handlers) else {
    return None
  }
  @interop.js_prop(handlers, "consoleHistoryCache")
}

///|
// WKScriptMessageHandler has no abort signal. Promise.wait() shields such a
// call from cancellation, so bound the promise itself before awaiting it.
// language = javascript
extern "js" fn bound_ios_cache_reply(
  reply : @js.Promise[@js.Value],
  timeout_ms : Int32,
) -> @js.Promise[@js.Value] =
  #| (reply, ms) => {
  #|   let timer;
  #|   const deadline = new Promise((_, reject) => {
  #|     timer = setTimeout(() => reject(new Error("History cache timeout")), ms);
  #|   });
  #|   return Promise.race([reply, deadline]).finally(() => clearTimeout(timer));
  #| }

///|
async fn State::history_cache(
  self : State,
  token : String,
  action : @protocol.CloudHistoryCacheAction,
) -> @protocol.CloudHistoryCacheReply {
  if native_history_cache() {
    @interop.bridge_request(Local, @commands.cloud_history_cache, {
      token,
      action,
    }) catch {
      _ => Done
    }
  } else if ios_history_cache() is Some(handler) {
    let request : @protocol.CloudHistoryCacheRequest = { token, action, }
    let timeout = match action {
      Read(..) | List => HistoryCacheTimeoutMs
      _ => HistoryCacheShortTimeoutMs
    }
    try {
      let reply = @interop.js_method_promise(
        handler,
        "postMessage",
        @js.Value::from_json(request.to_json()),
      )
      @json.from_json(bound_ios_cache_reply(reply, timeout).wait().to_json())
    } catch {
      _ => Done
    }
  } else {
    self.indexed_history_cache(action)
  }
}

///|
fn State::cache_mutation(
  self : State,
  token : String?,
  action : @protocol.CloudHistoryCacheAction,
) -> @cmd.Cmd {
  guard token is Some(token) else { return @cmd.none }
  @cmd.custom_cmd(_ => {
    @js.Promise::from_async(() => ignore(self.history_cache(token, action)))
    |> ignore
  })
}

///|
fn cached_location(
  location : @protocol.CloudHistoryLocation?,
  projects : Map[@workspace.ProjectId, @workspace.Project],
) -> SessionLocation {
  fn project(raw : String, name : String) -> @workspace.ProjectId {
    let id = @workspace.ProjectId(raw)
    projects[id] = { id, name, }
    id
  }
  match location {
    None => Unresolved(None)
    Some(Independent) => Known(Standalone)
    Some(Project(raw, name)) => Unresolved(Some(project(raw, name)))
    Some(ProjectRoot(raw, name)) => Known(Project(project(raw, name)))
    Some(Worktree(raw, name, tree)) =>
      Known(Worktree(project(raw, name), @workspace.WorktreeId(tree)))
  }
}

///|
fn State::cache_location(
  self : State,
  session : Session,
) -> @protocol.CloudHistoryLocation? {
  match session.location {
    Known(Standalone) =>
      if session.github_resource is None {
        Some(Independent)
      } else {
        None
      }
    Known(Project(id)) =>
      self.project_name(id).map(name => ProjectRoot(id.0, name))
    Known(Worktree(id, tree)) =>
      self.project_name(id).map(name => Worktree(id.0, name, tree.0))
    Unresolved(Some(id)) =>
      self.project_name(id).map(name => Project(id.0, name))
    Unresolved(None) => None
  }
}

///|
fn State::cache_titles(
  self : State,
  token : String?,
  sessions : Array[Session],
) -> @cmd.Cmd {
  let titles : Map[String, String] = Map([])
  let locations : Map[String, @protocol.CloudHistoryLocation] = Map([])
  for session in sessions {
    if self.cache_location(session) is Some(location) {
      locations[session.id] = location
    }
    if session.title is Some(title) {
      titles[session.id] = title
    }
  }
  self.cache_mutation(token, SaveTitles(titles, locations~))
}

///|
fn State::read_persistent_history(
  self : State,
  session : String,
  token : String,
  emit : @cmd.Emit[Msg],
) -> (State, @cmd.Cmd) {
  let request = self.sequence + 1
  let conversation = self.conversations[session]
  (
    { ..self, sequence: request, }.replace(session, {
      ..conversation,
      request,
      history_reading: true,
      history_cache_request: Some(request),
    }),
    @cmd.custom_cmd(scheduler => {
      @js.Promise::from_async(() => {
        let timer = if native_history_cache() {
          None
        } else {
          let slow = Msg::HistoryCacheSlow(self.epoch, session, request)
          Some(
            @base_browser.schedule_timeout(
              () => scheduler.add(emit(slow)),
              HistoryRefreshDelayMs,
            ),
          )
        }
        defer (if timer is Some(timer) { timer.dispose() })
        let history = match
          self.history_cache(token, Read(session~, view=self.history_view)) {
          Page(Some(page)) => cached_history(page)
          _ => None
        }
        scheduler.add(
          emit(CachedHistoryLoaded(self.epoch, session, request, history)),
        )
      })
      |> ignore
    }),
  )
}

///|
/// Cached rows are navigation fallbacks only. Their titles and archive status
/// have not been confirmed by the Cloud catalog.
pub fn State::sidebar_sessions(self : State) -> Array[Session] {
  if self.sessions.is_empty() {
    self.cached_sessions
  } else {
    self.sessions
  }
}
