///|
const ArtifactMaxBytes : Int32 = 8 * 1024 * 1024

///|
/// Stream-level wire cap for `allow_large=true` Cloud JSON envelopes, large
/// enough for 8 MiB UTF-8 content with JSON escaping while preventing unbounded
/// multi-hundred-megabyte downloads from stalling or OOMing the tab.
const ArtifactMaxWireBytes : Int32 = 24 * 1024 * 1024

///|
#derive(Eq)
priv enum ArtifactOrigin {
  HostOrigin(
    channel~ : @interop.ChannelId,
    workspace~ : @common.Uri?,
    standalone_store~ : @common.Uri?,
    checkout~ : @common.Uri?,
  )
  // Keep credentials out of ArtifactOwner so Bearer tokens can never reach
  // DOM attributes (`data-artifact-owner`, `data-artifact-loaded`) or keys.
  CloudOrigin(account~ : String, epoch~ : Int32, workspace~ : Int32?)
  NoOrigin
}

///|
#derive(Eq)
priv struct ArtifactOwner {
  origin : ArtifactOrigin
  session : String
  archived : Bool
  followup_enabled : Bool
}

///|
/// An action requested from the preview of a particular artifact.
pub(all) enum ArtifactInteraction {
  AttachState(@mention_context.ArtifactSnapshot)
  RequestFollowup(
    prompt~ : String,
    title~ : String,
    snapshot~ : @mention_context.ArtifactSnapshot?,
  )
}

///|
fn Input::file_origin(self : Input) -> ArtifactOrigin {
  match (self.focused, self.cloud_account, self.cloud_access) {
    (Some(channel), _, _) =>
      HostOrigin(
        channel~,
        workspace=self.current_project,
        standalone_store=self.standalone_store,
        checkout=self.root,
      )
    (None, Some(account), Some(access)) =>
      CloudOrigin(account~, epoch=access.epoch, workspace=self.cloud_workspace)
    _ => NoOrigin
  }
}

///|
/// Session artifacts survive checkout loss. Ordinary paths require a current directory.
fn ArtifactOrigin::cloud_target(
  self : ArtifactOrigin,
  reference : String,
) -> (String, @protocol.CloudFileScope)? {
  guard self is CloudOrigin(workspace~, ..) &&
    @workspace_file_ref.parse(
      @workspace_file_ref.FenceLanguage,
      reference,
      closed=true,
    )
    is Some(file) else {
    return None
  }
  match file.artifact_path() {
    Some(path) => Some((path, Artifact))
    None if workspace is Some(_) => Some((file.normalized_path(), Workspace))
    None => None
  }
}

///|
fn Input::artifact_owner(self : Input) -> ArtifactOwner {
  {
    origin: self.file_origin(),
    session: self.active_session,
    archived: self.archived,
    followup_enabled: self.source is OpenSeek && !self.archived,
  }
}

///|
fn ArtifactOrigin::key(
  self : ArtifactOrigin,
  session : String,
  archived : Bool,
  followup? : Bool,
) -> String {
  let fields : Array[String] = match self {
    HostOrigin(channel~, workspace~, standalone_store~, checkout~) =>
      [
        "host",
        channel.uri_authority(),
        workspace.map_or("", uri => uri.to_string()),
        standalone_store.map_or("", uri => uri.to_string()),
        checkout.map_or("", uri => uri.to_string()),
      ]
    CloudOrigin(account~, epoch~, workspace~) =>
      [
        "cloud",
        account,
        epoch.to_string(),
        workspace.map_or("", version => version.to_string()),
      ]
    NoOrigin => ["none"]
  }
  fields.push(session)
  fields.push(archived.to_string())
  if followup is Some(enabled) {
    fields.push(enabled.to_string())
  }
  Json(fields).stringify()
}

///|
fn ArtifactOwner::key(self : ArtifactOwner) -> String {
  self.origin.key(self.session, self.archived, followup=self.followup_enabled)
}

///|
#derive(Eq)
priv enum ArtifactFailure {
  Unavailable
  Oversized
  PreviewUnavailable
  ReadError(String)
  CloudError(@cloud_client.Failure)
}

///|
fn ArtifactFailure::message(
  self : ArtifactFailure,
  locale : @i18n.Locale,
) -> String {
  match self {
    Unavailable => ui(locale, ArtifactUnavailable)
    Oversized => ui(locale, ArtifactOversized)
    PreviewUnavailable => ui(locale, ArtifactPreviewUnavailable)
    ReadError(error) => error
    CloudError(failure) => failure.text(locale)
  }
}

///|
fn ArtifactFailure::is_retryable(self : ArtifactFailure) -> Bool {
  match self {
    Unavailable | Oversized | PreviewUnavailable => false
    ReadError(_) => true
    CloudError(Unreachable | Malformed) => true
    CloudError(Http(code)) =>
      code == 408 || code == 409 || code == 429 || code >= 500
    CloudError(_) => false
  }
}

///|
priv enum ArtifactReadResult {
  ArtifactReply(@protocol.ReadFileReply)
  ArtifactUnchanged
  ArtifactHostError(String)
  ArtifactCloudError(@cloud_client.Failure, @cloud_client.Access)
}

///|
fn utf8_byte_length_exceeds(content : String, limit : Int32) -> Bool {
  let len = content.length()
  if len > limit {
    return true
  }
  if len <= limit / 3 {
    return false
  }
  let mut bytes = 0
  let mut i = 0
  while i < len {
    let unit = content.code_unit_at(i).to_int()
    if unit <= 0x7F {
      bytes += 1
      i += 1
    } else if unit <= 0x7FF {
      bytes += 2
      i += 1
    } else if unit >= 0xD800 && unit <= 0xDBFF && i + 1 < len {
      let low = content.code_unit_at(i + 1).to_int()
      if low >= 0xDC00 && low <= 0xDFFF {
        bytes += 4
        i += 2
      } else {
        bytes += 3
        i += 1
      }
    } else {
      bytes += 3
      i += 1
    }
    if bytes > limit {
      return true
    }
  }
  false
}

///|
fn valid_cloud_session_id(session : String) -> Bool {
  !session.is_empty() &&
  session != "." &&
  session != ".." &&
  !session.contains("/") &&
  !session.contains("\\")
}

///|
// language = javascript
extern "js" fn same_abort_controller(
  a : @js_async.AbortController,
  b : @js_async.AbortController,
) -> Bool =
  #|(a, b) => a === b

///|
// language = javascript
extern "js" fn ignore_promise(promise : @js_async.Promise[Unit]) -> Unit =
  #|p => { p.catch(() => {}); }

///|
/// Tracks active Cloud artifact fetches for one mounted transcript component so
/// retries, owner transitions (archive/account/epoch), and unmount all abort
/// in-flight downloads cleanly.
priv struct ArtifactFetchScope(Map[String, @js_async.AbortController])

///|
fn ArtifactFetchScope::new() -> ArtifactFetchScope {
  ArtifactFetchScope(Map([]))
}

///|
fn ArtifactFetchScope::start(
  self : ArtifactFetchScope,
  reference : String,
) -> @js_async.AbortController {
  if self.0.get(reference) is Some(previous) {
    previous.abort()
  }
  let controller = @js_async.AbortController::new()
  self.0[reference] = controller
  controller
}

///|
fn ArtifactFetchScope::finish(
  self : ArtifactFetchScope,
  reference : String,
  controller : @js_async.AbortController,
) -> Unit {
  if self.0.get(reference) is Some(current) &&
    same_abort_controller(current, controller) {
    self.0.remove(reference)
  }
}

///|
fn ArtifactFetchScope::abort(
  self : ArtifactFetchScope,
  reference : String,
) -> Unit {
  if self.0.get(reference) is Some(controller) {
    self.0.remove(reference)
    controller.abort()
  }
}

///|
fn ArtifactFetchScope::abort_all(self : ArtifactFetchScope) -> Unit {
  let controllers = self.0.values().collect()
  self.0.clear()
  for controller in controllers {
    controller.abort()
  }
}

///|
#derive(Eq)
priv enum ArtifactFileState {
  LoadingArtifact(Int32)
  ReadyArtifact(String)
  FailedArtifact(ArtifactFailure)
}

///|
#derive(Eq)
priv struct ArtifactFileCache(Map[String, ArtifactFileState])

///|
fn ArtifactFileCache::empty() -> ArtifactFileCache {
  ArtifactFileCache(Map([]))
}

///|
fn artifact_file_view(
  file : @workspace_file_ref.WorkspaceFileRef,
  locale : @i18n.Locale,
  open : @cmd.Emit[String],
  owner : ArtifactOwner,
) -> @html.Html {
  let card = @markdown.workspace_file_card(
    locale,
    file,
    Some(path => open(path)),
  )
  if !(file.extension is Some("html" | "htm" | "svg")) {
    return card
  }
  let owner_key = owner.key()
  let children : Map[String, @html.Html] = Map([
    (
      "fallback:\{owner_key}",
      @html.div(
        style=["display:none"],
        attrs=@html.Attrs::build().data_set("artifact-fallback", ""),
        [
          card,
          @html.div(class="chat-artifact-error-row", [
            @html.p(
              class="chat-artifact-error",
              style=["display:none"],
              attrs=@html.Attrs::build()
                .data_set("artifact-error", "")
                .attribute("role", "alert")
                .attribute("aria-live", "polite"),
              "",
            ),
            @html.button(
              type_="button",
              class="chat-artifact-retry",
              style=["display:none"],
              attrs=@html.Attrs::build()
                .data_set("artifact-retry", "")
                .aria_label("\{ui(locale, ArtifactRetry)} \{file.name}"),
              ui(locale, ArtifactRetry),
            ),
          ]),
        ],
      ),
    ),
    (
      "frame:\{owner_key}",
      @html.iframe(
        class="chat-artifact-frame",
        title=file.name,
        sandbox="allow-scripts",
        style=[
          "display:none", "width:100%", "height:1px", "border:0", "background:transparent",
          "opacity:0",
        ],
        attrs=@html.Attrs::build().referrerpolicy("no-referrer"),
      ),
    ),
    (
      "context:\{owner_key}",
      @html.button(
        type_="button",
        class="chat-artifact-context",
        style=["display:none"],
        disabled=owner.archived,
        ui(locale, AskWithCurrentSettings),
      ),
    ),
  ])
  @html.div(
    class="chat-artifact-file",
    attrs=@html.Attrs::build()
      .data_set("transcript-artifact", file.path)
      .data_set("artifact-name", file.name)
      .data_set("artifact-owner", owner_key),
    children,
  )
}

///|
fn discover_artifact_files(emit : @cmd.Emit[Msg]) -> @cmd.Cmd {
  @cmd.custom_cmd(
    scheduler => {
      for
        element in @dom.document().query_selector_all(
          "[data-transcript-artifact]",
        ) {
        if element.get_attribute("data-transcript-artifact") is Some(reference) {
          scheduler.add(emit(ArtifactRequested(reference)))
        }
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// Shared Host/Cloud file-read command builder reused by both interactive
/// artifacts (`ArtifactFileCache`) and inline file excerpts (`ExcerptStore`).
fn start_transcript_file_read(
  owner : ArtifactOwner,
  cloud_access : @cloud_client.Access?,
  reference : String,
  max_bytes~ : Int32,
  max_wire_bytes~ : Int32,
  request_id~ : Int32,
  emit~ : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
  cached_sig? : String,
  on_resolved~ : (ArtifactOwner, Int32, String, ArtifactReadResult) -> Msg,
) -> Result[@cmd.Cmd, ArtifactFailure] {
  match owner.origin {
    HostOrigin(channel~, workspace~, standalone_store~, checkout~) => {
      guard @transcript.file_target(
          workspace,
          checkout,
          owner.session,
          owner.archived,
          reference,
          standalone_store?,
        )
        is Some((root_uri, path)) &&
        @resource.path_for(root_uri, channel) is Some(root) else {
        return Err(Unavailable)
      }
      let stat_path = match cached_sig {
        Some(sig) if !sig.is_empty() =>
          @resource.path_for(
            @resource.join_relative(root_uri, @pathx.Relative(path)),
            channel,
          ).map(abs => (abs, sig))
        _ => None
      }
      Ok(
        @cmd.custom_cmd(scheduler => {
          @js.Promise::from_async(() => {
            let unchanged = match stat_path {
              Some((abs_path, sig)) =>
                try {
                  let stat = @interop.bridge_request(
                    channel,
                    @commands.fs_stat_files,
                    { paths: [abs_path], },
                  )
                  stat.stats is [{ signature: Present(current), .. }] &&
                  current == sig
                } catch {
                  _ => false
                }
              None => false
            }
            let result = if unchanged {
              ArtifactUnchanged
            } else {
              ArtifactReply(
                @interop.bridge_request(channel, @commands.fs_read_file, {
                  path,
                  root: Some(root),
                  max_bytes: Some(max_bytes),
                }),
              ) catch {
                error => ArtifactHostError(error.to_string())
              }
            }
            scheduler.add(
              emit(on_resolved(owner, request_id, reference, result)),
            )
          })
          |> ignore
        }),
      )
    }
    CloudOrigin(epoch~, ..) => {
      guard cloud_access is Some(access) &&
        access.epoch == epoch &&
        valid_cloud_session_id(owner.session) &&
        owner.origin.cloud_target(reference) is Some((path, scope)) else {
        return Err(Unavailable)
      }
      Ok(
        @cmd.custom_cmd(scheduler => {
          let controller = fetches.map(scope => scope.start(reference))
          let promise = @js_async.Promise::from_async(
            () => {
              defer (match (fetches, controller) {
                (Some(scope), Some(controller)) =>
                  scope.finish(reference, controller)
                _ => ()
              })
              let result = try {
                match
                  @cloud_client.read_file_if_changed(
                    access.token,
                    owner.session,
                    path,
                    if_none_match?=cached_sig,
                    allow_large=true,
                    max_wire_bytes~,
                    scope~,
                  ) {
                  None => ArtifactUnchanged
                  Some(reply) => ArtifactReply(reply)
                }
              } catch {
                err =>
                  if @async.is_being_cancelled() {
                    return
                  } else {
                    match err {
                      @cloud_client.RequestError(failure) =>
                        ArtifactCloudError(failure, access)
                      _ => ArtifactCloudError(Unreachable, access)
                    }
                  }
              }
              if @async.is_being_cancelled() {
                return
              }
              scheduler.add(
                emit(on_resolved(owner, request_id, reference, result)),
              )
            },
            abort_signal?=controller.map(controller => controller.signal()),
          )
          ignore_promise(promise)
        }),
      )
    }
    NoOrigin => Err(Unavailable)
  }
}

///|
fn classify_file_read_failure(
  result : ArtifactReadResult,
) -> (ArtifactFailure, @cloud_client.Access?) {
  match result {
    ArtifactReply(@protocol.Oversized) => (Oversized, None)
    ArtifactReply(_) | ArtifactUnchanged => (PreviewUnavailable, None)
    ArtifactHostError(error) => (ReadError(error), None)
    ArtifactCloudError(Unauthorized, access) =>
      (CloudError(Unauthorized), Some(access))
    ArtifactCloudError(Http(413), _) => (Oversized, None)
    ArtifactCloudError(Http(404), _) => (Unavailable, None)
    ArtifactCloudError(Busy, _) => (CloudError(Http(409)), None)
    ArtifactCloudError(Http(code), _) => {
      let failure = CloudError(Http(code))
      (if failure.is_retryable() { failure } else { Unavailable }, None)
    }
    ArtifactCloudError(failure, _) => (CloudError(failure), None)
  }
}

///|
fn ArtifactFileCache::begin_read(
  self : ArtifactFileCache,
  owner : ArtifactOwner,
  cloud_access : @cloud_client.Access?,
  reference : String,
  request_id : Int32,
  emit : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
) -> (ArtifactFileCache, @cmd.Cmd, Bool) {
  if self.0.contains(reference) {
    return (self, @cmd.none, false)
  }
  let files = self.0.copy()
  match
    start_transcript_file_read(
      owner,
      cloud_access,
      reference,
      max_bytes=ArtifactMaxBytes,
      max_wire_bytes=ArtifactMaxWireBytes,
      request_id~,
      emit~,
      fetches?,
      on_resolved=(o, id, r, res) => ArtifactResolved(o, id, r, res),
    ) {
    Ok(command) => {
      files[reference] = LoadingArtifact(request_id)
      (ArtifactFileCache(files), command, true)
    }
    Err(failure) => {
      files[reference] = FailedArtifact(failure)
      (ArtifactFileCache(files), @cmd.none, false)
    }
  }
}

///|
fn ArtifactFileCache::retry_read(
  self : ArtifactFileCache,
  owner : ArtifactOwner,
  cloud_access : @cloud_client.Access?,
  reference : String,
  request_id : Int32,
  emit : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
) -> (ArtifactFileCache, @cmd.Cmd, Bool) {
  guard self.0.get(reference) is Some(FailedArtifact(failure)) &&
    failure.is_retryable() else {
    return (self, @cmd.none, false)
  }
  let files = self.0.copy()
  files.remove(reference)
  ArtifactFileCache(files).begin_read(
    owner,
    cloud_access,
    reference,
    request_id,
    emit,
    fetches?,
  )
}

///|
fn ArtifactFileCache::settle(
  self : ArtifactFileCache,
  reference : String,
  request_id : Int32,
  result : ArtifactReadResult,
) -> (ArtifactFileCache, @cloud_client.Access?) {
  guard self.0.get(reference) is Some(LoadingArtifact(expected)) &&
    expected == request_id else {
    return (self, None)
  }
  let files = self.0.copy()
  let mut unauthorized : @cloud_client.Access? = None
  files[reference] = match result {
    ArtifactReply(@protocol.Content(content~, ..)) =>
      if utf8_byte_length_exceeds(content, ArtifactMaxBytes) {
        FailedArtifact(Oversized)
      } else {
        ReadyArtifact(content)
      }
    other => {
      let (failure, expired) = classify_file_read_failure(other)
      unauthorized = expired
      FailedArtifact(failure)
    }
  }
  (ArtifactFileCache(files), unauthorized)
}

///|
#derive(Eq)
priv struct ArtifactHostContext {
  theme : String
  locale : @i18n.Locale
  font_size : Int32
}

///|
fn ArtifactFileCache::apply_after_render(
  self : ArtifactFileCache,
  owner : ArtifactOwner,
  context~ : () -> ArtifactHostContext,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      let host = context()
      let key = owner.key()
      for reference, state in self.0 {
        settle_artifact_frames(
          reference,
          state,
          key,
          followup_enabled=owner.followup_enabled,
          theme=host.theme,
          locale=host.locale,
          font_size=host.font_size,
        )
      }
    },
    kind=@cmd.after_render,
  )
}
