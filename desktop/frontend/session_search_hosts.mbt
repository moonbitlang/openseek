// Debounced, generation-fenced host conversation body search for Work mode.
// Title filtering stays synchronous in the sidebar; this module runs
// `session.search` across every connected OpenSeek host, cancels superseded
// requests, discards stale replies, and projects body hits, excerpts, errors,
// and source coverage into `@sidebar.SearchState`.

///|
const SessionSearchDebounceMs : Int32 = 150

///|
const SessionSearchMaxHits : Int32 = 100

///|
#derive(Eq)
priv enum HostBodySearchPhase {
  Pending
  Ready(
    hits~ : Array[@protocol.SessionSearchHit],
    has_more~ : Bool,
    errors~ : Array[String],
    body_error~ : @protocol.SessionSearchError?,
  )
  Failed(@interop.BridgeProblem)
}

///|
#derive(Eq)
priv struct HostSessionSearchState {
  generation : Int32
  query : String
  hosts : Map[@interop.ChannelId, HostBodySearchPhase]
}

///|
fn HostSessionSearchState::empty() -> HostSessionSearchState {
  { generation: 0, query: "", hosts: Map([]), }
}

///|
fn HostSessionSearchState::reconcile(
  self : HostSessionSearchState,
  mode : @sidebar.Mode,
  query : String,
  devices : Array[DeviceState],
) -> HostSessionSearchState {
  let trimmed = query.trim().to_owned()
  if mode != WorkMode || trimmed.is_empty() {
    if self.query.is_empty() && self.hosts.is_empty() {
      return self
    }
    return { generation: self.generation + 1, query: "", hosts: Map([]), }
  }
  if trimmed != self.query {
    let hosts : Map[@interop.ChannelId, HostBodySearchPhase] = Map([])
    for dev in devices {
      if dev.bridge is Connected {
        hosts[dev.channel] = Pending
      }
    }
    return { generation: self.generation + 1, query: trimmed, hosts, }
  }
  let mut changed = false
  let connected : Set[@interop.ChannelId] = Set([])
  for dev in devices {
    if dev.bridge is Connected {
      connected.insert(dev.channel)
      if !self.hosts.contains(dev.channel) {
        changed = true
      }
    }
  }
  for channel, _ in self.hosts {
    if !connected.contains(channel) {
      changed = true
    }
  }
  if !changed {
    return self
  }
  let hosts : Map[@interop.ChannelId, HostBodySearchPhase] = Map([])
  for dev in devices {
    if dev.bridge is Connected {
      hosts[dev.channel] = self.hosts.get(dev.channel).unwrap_or(Pending)
    }
  }
  { ..self, hosts, }
}

///|
fn HostSessionSearchState::apply_reply(
  self : HostSessionSearchState,
  channel : @interop.ChannelId,
  generation : Int32,
  result : Result[@protocol.SessionSearchReply, @interop.BridgeProblem],
) -> HostSessionSearchState {
  guard generation == self.generation && !self.query.is_empty() else {
    return self
  }
  guard self.hosts.contains(channel) else { return self }
  let hosts = self.hosts.copy()
  match result {
    Ok(reply) => {
      if reply.cancelled {
        return self
      }
      hosts[channel] = Ready(
        hits=reply.hits,
        has_more=reply.has_more,
        errors=reply.errors,
        body_error=reply.body_error,
      )
    }
    Err(problem) => hosts[channel] = Failed(problem)
  }
  { ..self, hosts, }
}

///|
priv suberror SessionBodySearchSub {
  Query(@interop.ChannelId, Int32, String, Int32, @cmd.Emit[Msg])
}

///|
fn cancel_host_session_search(
  channel : @interop.ChannelId,
  generation : Int32,
) -> Unit {
  @js.Promise::from_async(() => {
    ignore(
      @interop.bridge_request(channel, @commands.session_cancel_search, {
        generation,
      }),
    ) catch {
      _ => ()
    }
  })
  |> ignore
}

///|
fn session_body_search_loader(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  guard payload
    is SessionBodySearchSub::Query(channel, generation, query, delay_ms, emit) else {
    return None
  }
  let mut emit = emit
  let mut active = true
  let mut dispatched = false
  let mut settled = false
  let timer = @dom.window().set_timeout(
    () => {
      guard active else { return }
      dispatched = true
      @js.Promise::from_async(() => {
        let result : Result[
          @protocol.SessionSearchReply,
          @interop.BridgeProblem,
        ] = Ok(
          @interop.bridge_request(channel, @commands.session_search, {
            query,
            include_archived: false,
            generation: Some(generation),
            limit: Some(SessionSearchMaxHits),
            include_titles: Some(false),
          }),
        ) catch {
          error => Err(@interop.bridge_problem(error))
        }
        settled = true
        if active {
          scheduler.add(
            emit(SessionSearchBodyLoaded(channel~, generation~, result~)),
          )
        }
      })
      |> ignore
    },
    delay_ms,
  )
  Some({
    unload: _ => {
      active = false
      @dom.window().clear_timeout(timer)
      if dispatched && !settled {
        cancel_host_session_search(channel, generation)
      }
    },
    update_tagger: payload => {
      guard payload is SessionBodySearchSub::Query(_, _, _, _, next_emit) else {
        return
      }
      emit = next_emit
    },
  })
}

///|
fn Model::session_search_subscriptions(
  self : Model,
  emit : @cmd.Emit[Msg],
) -> @sub.Sub {
  let state = self.session_search_hosts
  guard self.sidebar_mode is WorkMode && !state.query.is_empty() else {
    return @sub.none
  }
  let subs : Array[@sub.Sub] = []
  for dev in self.devices {
    guard dev.bridge is Connected &&
      state.hosts.get(dev.channel) is Some(Pending) else {
      continue
    }
    subs.push(
      @sub.custom_sub(
        "session-body-search:\{dev.channel.uri_authority()}:\{state.generation}",
        Local,
        SessionBodySearchSub::Query(
          dev.channel,
          state.generation,
          state.query,
          SessionSearchDebounceMs,
          emit,
        ),
        @sub.SubLoader(session_body_search_loader),
      ),
    )
  }
  @sub.batch(subs)
}

///|
fn to_conversation_excerpt(
  excerpt : @protocol.SessionSearchExcerpt,
) -> @conversation.SearchExcerpt {
  {
    text: excerpt.text,
    role: match excerpt.role {
      User => @conversation.User
      Assistant => @conversation.Assistant
    },
    match_start: excerpt.match_start,
    match_end: excerpt.match_end,
  }
}

///|
fn Model::search_host_label(
  self : Model,
  channel : @interop.ChannelId,
) -> String? {
  if channel == Local {
    return None
  }
  self.console.roster
  .iter()
  .find_first(host => host.id == channel.device_id())
  .map(host => host.name)
}

///|
fn section_has_codex_rows(sections : Array[@section.Input]) -> Bool {
  fn rows_have_codex(rows : Array[@conversation.Input]) -> Bool {
    for row in rows {
      if row.id().source() is @conversation.CodexLive {
        return true
      }
    }
    false
  }

  for section in sections {
    for entry in section.entries {
      match entry {
        @section.Project(project) =>
          if rows_have_codex(project.conversations) {
            return true
          }
        @section.Conversation(row) => if rows_have_codex([row]) { return true }
        @section.Placeholder(_) => ()
      }
    }
  }
  false
}

///|
/// Project the active mode's host body-search matches, excerpts, loading/error
/// status, and source coverage into `@sidebar.SearchState`.
fn Model::sidebar_search_state(
  self : Model,
  work_sections : Array[@section.Input],
) -> @sidebar.SearchState {
  if self.session_search.query().trim().is_empty() {
    return @sidebar.SearchState::empty()
  }
  if self.sidebar_mode is ChatMode {
    return {
      ..@sidebar.SearchState::empty(),
      coverage_note: Some(
        @sidebar_messages.text(self.locale, SearchTitlesOnlyCloud),
      ),
    }
  }
  let state = self.session_search_hosts
  let body_matches : Set[@conversation.Id] = Set([])
  let excerpts : Map[@conversation.Id, @conversation.SearchExcerpt] = Map([])
  let errors : Array[String] = []
  let mut searching_bodies = false
  let mut has_more = false
  let format_error = (dev : DeviceState, message : String) => {
    match self.search_host_label(dev.channel) {
      Some(name) => "\{name}: \{message}"
      None => message
    }
  }
  for dev in self.devices {
    if !(dev.bridge is Connected) {
      continue
    }
    match state.hosts.get(dev.channel) {
      Some(Pending) | None => searching_bodies = true
      Some(Failed(problem)) =>
        errors.push(format_error(dev, problem.text(self.locale)))
      Some(Ready(hits~, has_more=host_more, errors=store_errors, body_error~)) => {
        if host_more {
          has_more = true
        }
        if body_error is Some(err) {
          errors.push(format_error(dev, err.message))
        }
        for err in store_errors {
          errors.push(format_error(dev, err))
        }
        let archived_ids = Set::from_iter(
          dev.archived.iter().map(item => item.id),
        )
        let channel = dev.channel.uri_authority()
        for hit in hits {
          if hit.archived || archived_ids.contains(hit.session) {
            continue
          }
          guard @resource.of_path(dev.channel, hit.workspace) is Some(workspace) &&
            !dev.is_chat_workspace(workspace) else {
            continue
          }
          let id = @conversation.Id(
            source=@conversation.OpenSeekLive,
            channel~,
            conversation=hit.session,
            root=workspace.path,
          )
          if hit.excerpt is Some(excerpt) {
            body_matches.insert(id)
            excerpts[id] = to_conversation_excerpt(excerpt)
          } else if hit.title_matched {
            body_matches.insert(id)
          }
        }
      }
    }
  }
  let coverage_note = if section_has_codex_rows(work_sections) {
    Some(@sidebar_messages.text(self.locale, SearchCoverageCodexTitlesOnly))
  } else {
    None
  }
  { searching_bodies, body_matches, excerpts, errors, has_more, coverage_note, }
}

///|
/// Return live hits reported by host `session.search` for `dev` and `workspace`
/// that are not yet present in `dev.sessions` (e.g. written by CLI since the
/// last `session.list`).
fn Model::unlisted_search_hit_items(
  self : Model,
  dev : DeviceState,
  workspace : @common.Uri,
  listed~ : (String) -> Bool,
  archived~ : (String) -> Bool,
  existing~ : Array[@transcript.SessionListItem],
) -> Array[@transcript.SessionListItem] {
  guard self.sidebar_mode is WorkMode &&
    !self.session_search_hosts.query.is_empty() &&
    self.session_search_hosts.hosts.get(dev.channel) is Some(Ready(hits~, ..)) else {
    return []
  }
  let added : Array[@transcript.SessionListItem] = []
  for hit in hits {
    if hit.archived || listed(hit.session) || archived(hit.session) {
      continue
    }
    guard @resource.of_path(dev.channel, hit.workspace) is Some(hit_workspace) &&
      hit_workspace == workspace &&
      !dev.is_chat_workspace(hit_workspace) else {
      continue
    }
    if existing.any(item => item.id == hit.session) ||
      added.any(item => item.id == hit.session) {
      continue
    }
    added.push({
      id: hit.session,
      title: if hit.title.is_empty() {
        None
      } else {
        Some(hit.title)
      },
      workspace,
      workspace_name: workspace.path,
      updated_at_ms: hit.updated_at_ms,
      model_settings: None,
      pull_requests: [],
    })
  }
  added
}
