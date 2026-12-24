// Lazy, bounded local-image projection for transcript Markdown. The durable
// transcript keeps the model-authored path; this component cache contains only
// display data for the conversation currently mounted in the page.

///|
fn transcript_image_observer(
  on_image : (String) -> Unit,
) -> @dom.IntersectionObserver {
  @dom.IntersectionObserver::new((entries, observer) => {
    for entry in entries {
      if !image_entry_intersects(entry) {
        continue
      }
      let target = image_entry_target(entry)
      observer.unobserve(target)
      if target.get_attribute("data-transcript-image") is Some(path) &&
        path != "" {
        on_image(path)
      }
    }
  })
}

///|
/// Observe every image placeholder currently rendered under `transcript`.
fn observe_transcript_images(
  observer : @dom.IntersectionObserver,
  transcript : @dom.Element,
) -> Unit {
  for image in transcript.query_selector_all("img[data-transcript-image]") {
    observer.observe(image)
  }
}

///|
const ImageMaxBytes : Int32 = 20 * 1024 * 1024

///|
const ImageMaxWireBytes : Int32 = 32 * 1024 * 1024

///|
const ImageMaxBase64Chars : Int32 = (ImageMaxBytes + 2) / 3 * 4

///|
const MaxAutoImageRetries : Int32 = 2

///|
fn image_retry_delay_ms(attempt : Int32) -> Int32 {
  if attempt <= 1 {
    1500
  } else {
    3000
  }
}

///|
#derive(Eq)
priv enum LocalImageState {
  ImageLoading(Int32)
  ImageReady(String)
  ImageRetryable(Int32)
  ImageUnavailable
}

///|
#derive(Eq)
priv struct ImageOwner {
  origin : ArtifactOrigin
  session : String
  archived : Bool
}

///|
#derive(Eq, Debug)
priv enum ImageReadTarget {
  HostImageRead(@interop.ChannelId, @protocol.ReadFilePayload)
  CloudImageRead(
    session~ : String,
    path~ : String,
    scope~ : @protocol.CloudFileScope,
  )
}

///|
#derive(Eq)
priv struct ImageCache(Map[String, LocalImageState])

///|
priv enum ImageReadResult {
  ImageReadReady(String)
  ImageReadRetryable
  ImageReadUnavailable
  ImageReadUnauthorized(@cloud_client.Access)
}

///|
fn Input::image_owner(self : Input) -> ImageOwner {
  let origin = match (self.focused, self.cloud_account, self.cloud_access) {
    (Some(channel), _, _) =>
      HostOrigin(
        channel~,
        workspace=self.current_project,
        standalone_store=self.standalone_store,
        checkout=self.root,
      )
    (None, Some(account), Some(access)) =>
      CloudOrigin(account~, epoch=access.epoch)
    _ => NoOrigin
  }
  { origin, session: self.active_session, archived: self.archived, }
}

///|
fn ImageOwner::key(self : ImageOwner) -> String {
  match self.origin {
    HostOrigin(channel~, workspace~, standalone_store~, checkout~) =>
      Json([
        "host",
        channel.uri_authority(),
        workspace.map(uri => uri.to_string()).unwrap_or(""),
        standalone_store.map(uri => uri.to_string()).unwrap_or(""),
        checkout.map(uri => uri.to_string()).unwrap_or(""),
        self.session,
        self.archived.to_string(),
      ]).stringify()
    CloudOrigin(account~, epoch~) =>
      Json([
        "cloud",
        account,
        epoch.to_string(),
        self.session,
        self.archived.to_string(),
      ]).stringify()
    NoOrigin =>
      Json(["none", self.session, self.archived.to_string()]).stringify()
  }
}

///|
fn ImageCache::empty() -> ImageCache {
  ImageCache(Map([]))
}

///|
/// Start at most one in-flight read for a path in this conversation. A
/// root-relative or session-artifact path waits without entering the cache
/// while its owning root or Cloud access is unresolved, so a later owner
/// update can re-observe and request it. Entries waiting in `ImageRetryable`
/// are driven by bounded backoff or an explicit recovery signal rather than
/// unrelated DOM mutation re-observations.
fn ImageCache::begin_read(
  self : ImageCache,
  owner : ImageOwner,
  cloud_access : @cloud_client.Access?,
  path : String,
  emit : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
) -> (ImageCache, @cmd.Cmd) {
  if self.0.get(path) is Some(ImageLoading(_) | ImageRetryable(_)) {
    return (self, @cmd.none)
  }
  self.start_attempt(owner, cloud_access, path, 1, emit, fetches?)
}

///|
fn ImageCache::start_attempt(
  self : ImageCache,
  owner : ImageOwner,
  cloud_access : @cloud_client.Access?,
  path : String,
  attempt : Int32,
  emit : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
) -> (ImageCache, @cmd.Cmd) {
  guard owner.read_target(path) is Some(target) else {
    return (self, @cmd.none)
  }
  if target is CloudImageRead(..) {
    guard owner.origin is CloudOrigin(epoch~, ..) &&
      cloud_access is Some(access) &&
      access.epoch == epoch else {
      return (self, @cmd.none)
    }
  }
  let entries = self.0.copy()
  entries[path] = ImageLoading(attempt)
  (
    ImageCache(entries),
    owner.read_image(target, cloud_access, path, emit, fetches?),
  )
}

///|
fn ImageCache::retry_due(
  self : ImageCache,
  owner : ImageOwner,
  cloud_access : @cloud_client.Access?,
  path : String,
  expected_attempt : Int32,
  emit : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
) -> (ImageCache, @cmd.Cmd) {
  guard expected_attempt <= MaxAutoImageRetries &&
    self.0.get(path) == Some(ImageRetryable(expected_attempt)) else {
    return (self, @cmd.none)
  }
  self.start_attempt(
    owner,
    cloud_access,
    path,
    expected_attempt + 1,
    emit,
    fetches?,
  )
}

///|
fn ImageCache::retry_all_retryable(
  self : ImageCache,
  owner : ImageOwner,
  cloud_access : @cloud_client.Access?,
  emit : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
) -> (ImageCache, @cmd.Cmd) {
  let retry_paths : Array[String] = []
  for path, state in self.0 {
    if state is ImageRetryable(_) {
      retry_paths.push(path)
    }
  }
  guard !retry_paths.is_empty() else { return (self, @cmd.none) }
  let mut cache = self
  let commands : Array[@cmd.Cmd] = []
  for path in retry_paths {
    let (next, cmd) = cache.start_attempt(
      owner,
      cloud_access,
      path,
      1,
      emit,
      fetches?,
    )
    cache = next
    commands.push(cmd)
  }
  (cache, @cmd.batch(commands))
}

///|
/// Apply cached results after Rabbita has reconciled transcript Markdown. The
/// renderer intentionally keeps local image paths out of `src`; this command
/// fills a recognized data URL or settles permanently unavailable nodes as alt
/// text, strictly scoped to the mounted transcript matching `owner`.
fn ImageCache::apply_after_render(
  self : ImageCache,
  owner : ImageOwner,
) -> @cmd.Cmd {
  let owner_key = owner.key()
  @cmd.custom_cmd(
    _ => {
      guard mounted_image_transcript(owner_key) is Some(transcript) else {
        return
      }
      for path, state in self.0 {
        match state {
          ImageReady(source) =>
            settle_transcript_image(transcript, path, Some(source))
          ImageUnavailable => settle_transcript_image(transcript, path, None)
          ImageLoading(_) | ImageRetryable(_) => ()
        }
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn mounted_image_transcript(owner_key : String) -> @dom.Element? {
  guard @dom.document().get_element_by_id("transcript").to_option()
    is Some(transcript) &&
    transcript.get_attribute("data-image-owner") == Some(owner_key) else {
    return None
  }
  Some(transcript)
}

///|
/// Remove the pending marker after either a successful read or a permanent
/// failure so the viewport observer does not keep retrying an unavailable
/// image. Scoped to `transcript` so stale callbacks cannot write into another
/// conversation's DOM.
fn settle_transcript_image(
  transcript : @dom.Element,
  path : String,
  source : String?,
) -> Unit {
  for image in transcript.query_selector_all("img[data-transcript-image]") {
    if image.get_attribute("data-transcript-image") != Some(path) {
      continue
    }
    image.remove_attribute("data-transcript-image")
    image_class_toggle(image, "pending", false)
    match source {
      Some(source) => image.set_attribute("src", source)
      None => image_class_toggle(image, "unavailable", true)
    }
  }
}

///|
fn is_raster_image_media_type(media_type : String) -> Bool {
  media_type is ("image/png" | "image/jpeg" | "image/gif" | "image/webp")
}

///|
fn is_retryable_cloud_image_failure(failure : @cloud_client.Failure) -> Bool {
  match failure {
    Unreachable | Malformed | Busy => true
    Http(code) => code == 408 || code == 409 || code == 429 || code >= 500
    _ => false
  }
}

///|
fn image_read_result_from_reply(
  reply : @protocol.ReadFileReply,
) -> ImageReadResult {
  match reply {
    @protocol.BinaryContent(data_base64~, media_type~, ..) if is_raster_image_media_type(
        media_type,
      ) &&
      data_base64.length() <= ImageMaxBase64Chars =>
      ImageReadReady("data:\{media_type};base64,\{data_base64}")
    _ => ImageReadUnavailable
  }
}

///|
test "image cache starts one read and settles only the pending entry" {
  let owner : ImageOwner = {
    origin: HostOrigin(
      channel=@interop.Local,
      workspace=@resource.of_path(@interop.Local, "/work"),
      standalone_store=None,
      checkout=@resource.of_path(@interop.Local, "/work"),
    ),
    session: "chat",
    archived: false,
  }
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (loading, _) = ImageCache::empty().begin_read(
    owner,
    None,
    "image.png",
    emit,
  )
  assert_true(loading.0.get("image.png") is Some(ImageLoading(1)))
  let (duplicate, _) = loading.begin_read(owner, None, "image.png", emit)
  assert_eq(duplicate.0.length(), 1)
  let (ready, _, unauthorized) = duplicate.settle(
    owner,
    "image.png",
    ImageReadReady("data:image/png;base64,iVBORw0KGgo="),
    emit,
  )
  assert_true(unauthorized is None)
  assert_true(
    ready.0.get("image.png")
    is Some(ImageReady("data:image/png;base64,iVBORw0KGgo=")),
  )
  // A late duplicate result cannot replace the already-settled display data.
  let (unchanged, _, _) = ready.settle(
    owner,
    "image.png",
    ImageReadUnavailable,
    emit,
  )
  assert_true(unchanged == ready)
  // A marker emitted after settlement represents a new or recreated image
  // node, so it must start a fresh read instead of projecting stale bytes.
  let (refreshed, _) = ready.begin_read(owner, None, "image.png", emit)
  assert_true(refreshed.0.get("image.png") is Some(ImageLoading(1)))
}

///|
test "image read targets preserve absolute, session-artifact, standalone, and rooted-relative paths" {
  fn host_read(path : String, root : String?) -> ImageReadTarget? {
    Some(
      HostImageRead(@interop.Local, {
        max_bytes: Some(ImageMaxBytes),
        path,
        root,
      }),
    )
  }
  guard @resource.of_path(@interop.Local, "/work/project") is Some(workspace) else {
    fail("expected an absolute workspace root")
  }
  guard @resource.of_path(@interop.Local, "/work/project/wt") is Some(checkout) else {
    fail("expected an absolute checkout root")
  }
  guard @resource.of_path(@interop.Local, "/home/user/.openseek/conversation")
    is Some(standalone_store) else {
    fail("expected an absolute standalone store root")
  }
  guard @resource.of_path(
      @interop.Local,
      "/home/user/.openseek/conversation/workspaces/chat",
    )
    is Some(standalone_checkout) else {
    fail("expected an absolute standalone checkout root")
  }
  let owner : ImageOwner = {
    origin: HostOrigin(
      channel=@interop.Local,
      workspace=Some(workspace),
      standalone_store=None,
      checkout=Some(checkout),
    ),
    session: "chat",
    archived: false,
  }
  assert_eq(
    owner.read_target("../image.png"),
    host_read("../image.png", Some("/work/project/wt")),
  )
  assert_eq(
    owner.read_target("/Users/me/image.png"),
    host_read("/Users/me/image.png", None),
  )
  assert_eq(
    owner.read_target("artifact/moonbit-deck-cover-v1.png"),
    host_read(
      ".openseek/sessions/chat/artifacts/moonbit-deck-cover-v1.png",
      Some("/work/project"),
    ),
  )
  assert_eq(
    owner.read_target("scratch/artifact/preview.png"),
    host_read(
      ".openseek/sessions/chat/scratch/artifact/preview.png",
      Some("/work/project"),
    ),
  )
  let archived_owner : ImageOwner = { ..owner, archived: true, }
  assert_eq(
    archived_owner.read_target("artifact/moonbit-deck-cover-v1.png"),
    host_read(
      ".openseek/archived/sessions/chat/artifacts/moonbit-deck-cover-v1.png",
      Some("/work/project"),
    ),
  )
  assert_eq(
    owner.read_target("artifact/sub/nested.png"),
    host_read("artifact/sub/nested.png", Some("/work/project/wt")),
  )
  let standalone_owner : ImageOwner = {
    origin: HostOrigin(
      channel=@interop.Local,
      workspace=None,
      standalone_store=Some(standalone_store),
      checkout=Some(standalone_checkout),
    ),
    session: "chat",
    archived: false,
  }
  assert_eq(
    standalone_owner.read_target("artifact/moonbit-deck-cover-v1.png"),
    host_read(
      "sessions/chat/artifacts/moonbit-deck-cover-v1.png",
      Some("/home/user/.openseek/conversation"),
    ),
  )
  assert_eq(
    standalone_owner.read_target("scratch/artifact/preview.png"),
    host_read(
      "sessions/chat/scratch/artifact/preview.png",
      Some("/home/user/.openseek/conversation"),
    ),
  )
  let archived_standalone : ImageOwner = { ..standalone_owner, archived: true, }
  assert_eq(
    archived_standalone.read_target("artifact/moonbit-deck-cover-v1.png"),
    host_read(
      "archived/sessions/chat/artifacts/moonbit-deck-cover-v1.png",
      Some("/home/user/.openseek/conversation"),
    ),
  )
  assert_eq(
    standalone_owner.read_target("artifact/sub/nested.png"),
    host_read(
      "artifact/sub/nested.png",
      Some("/home/user/.openseek/conversation/workspaces/chat"),
    ),
  )
  let unresolved_workspace : ImageOwner = {
    origin: HostOrigin(
      channel=@interop.Local,
      workspace=None,
      standalone_store=None,
      checkout=Some(checkout),
    ),
    session: "chat",
    archived: false,
  }
  assert_eq(
    unresolved_workspace.read_target("artifact/moonbit-deck-cover-v1.png"),
    None,
  )
  let unresolved_checkout : ImageOwner = {
    origin: HostOrigin(
      channel=@interop.Local,
      workspace=Some(workspace),
      standalone_store=None,
      checkout=None,
    ),
    session: "chat",
    archived: false,
  }
  assert_eq(unresolved_checkout.read_target("../image.png"), None)
}

///|
test "Cloud image read targets route artifacts and workspace paths while rejecting escapes" {
  fn cloud_read(
    path : String,
    scope : @protocol.CloudFileScope,
  ) -> ImageReadTarget? {
    Some(CloudImageRead(session="sess-1", path~, scope~))
  }
  let owner : ImageOwner = {
    origin: CloudOrigin(account="acct-1", epoch=2),
    session: "sess-1",
    archived: false,
  }
  assert_eq(
    owner.read_target("artifact/moonbit-deck-cover-v1.png"),
    cloud_read("moonbit-deck-cover-v1.png", Artifact),
  )
  assert_eq(
    owner.read_target("./artifact/./moonbit-deck-cover-v1.png"),
    cloud_read("moonbit-deck-cover-v1.png", Artifact),
  )
  assert_eq(
    owner.read_target("scratch/artifact/sub/preview.png"),
    cloud_read("sub/preview.png", Artifact),
  )
  assert_eq(
    owner.read_target("docs/diagram.png"),
    cloud_read("docs/diagram.png", Workspace),
  )
  assert_eq(
    owner.read_target("artifact/sub/nested.png"),
    cloud_read("artifact/sub/nested.png", Workspace),
  )
  assert_eq(owner.read_target("/Users/me/private.png"), None)
  assert_eq(owner.read_target("../secret.png"), None)
  let invalid_session : ImageOwner = { ..owner, session: "../escape", }
  assert_eq(
    invalid_session.read_target("artifact/moonbit-deck-cover-v1.png"),
    None,
  )
}

///|
test "image reply decoding and Cloud failure classification separate transient errors from absence" {
  assert_true(
    image_read_result_from_reply(
      @protocol.BinaryContent(
        data_base64="iVBORw0KGgo=",
        media_type="image/png",
        sig="s1",
      ),
    )
    is ImageReadReady("data:image/png;base64,iVBORw0KGgo="),
  )
  assert_true(
    image_read_result_from_reply(
      @protocol.BinaryContent(
        data_base64="JVBERi0=",
        media_type="application/pdf",
        sig="s2",
      ),
    )
    is ImageReadUnavailable,
  )
  assert_true(
    image_read_result_from_reply(@protocol.Oversized) is ImageReadUnavailable,
  )
  assert_true(is_retryable_cloud_image_failure(Unreachable))
  assert_true(is_retryable_cloud_image_failure(Malformed))
  assert_true(is_retryable_cloud_image_failure(Busy))
  assert_true(is_retryable_cloud_image_failure(Http(408)))
  assert_true(is_retryable_cloud_image_failure(Http(409)))
  assert_true(is_retryable_cloud_image_failure(Http(429)))
  assert_true(is_retryable_cloud_image_failure(Http(503)))
  assert_false(is_retryable_cloud_image_failure(Http(404)))
  assert_false(is_retryable_cloud_image_failure(Http(413)))
  assert_false(is_retryable_cloud_image_failure(Http(403)))
  assert_false(is_retryable_cloud_image_failure(Unauthorized))
}

///|
test "image owner keys isolate sessions, accounts, and standalone stores" {
  let cloud_a : ImageOwner = {
    origin: CloudOrigin(account="acct-1", epoch=1),
    session: "sess-a",
    archived: false,
  }
  let cloud_b : ImageOwner = { ..cloud_a, session: "sess-b", }
  assert_true(cloud_a.key() != cloud_b.key())
  let cloud_next_epoch : ImageOwner = {
    origin: CloudOrigin(account="acct-1", epoch=2),
    session: "sess-a",
    archived: false,
  }
  assert_true(cloud_a.key() != cloud_next_epoch.key())
}

///|
fn ImageCache::settle(
  self : ImageCache,
  owner : ImageOwner,
  path : String,
  result : ImageReadResult,
  emit : @cmd.Emit[Msg],
) -> (ImageCache, @cmd.Cmd, @cloud_client.Access?) {
  guard self.0.get(path) is Some(ImageLoading(attempt)) else {
    return (self, @cmd.none, None)
  }
  let entries = self.0.copy()
  match result {
    ImageReadReady(source) => {
      entries[path] = ImageReady(source)
      (ImageCache(entries), @cmd.none, None)
    }
    ImageReadRetryable => {
      entries[path] = ImageRetryable(attempt)
      let retry_cmd = if attempt <= MaxAutoImageRetries {
        @cmd.delay(
          emit(ImageRetryDue(owner, path, attempt)),
          image_retry_delay_ms(attempt),
        )
      } else {
        @cmd.none
      }
      (ImageCache(entries), retry_cmd, None)
    }
    ImageReadUnavailable => {
      entries[path] = ImageUnavailable
      (ImageCache(entries), @cmd.none, None)
    }
    ImageReadUnauthorized(access) => {
      // Keep the DOM placeholder pending so a refreshed Cloud token epoch can
      // re-observe and load the image without re-rendering the message.
      entries.remove(path)
      (ImageCache(entries), @cmd.none, Some(access))
    }
  }
}

///|
/// Resolve a Markdown image path to a Host or Cloud read target.
///
/// Host transcripts preserve absolute paths as-is, route session artifacts
/// (`artifact/<name>` and legacy `scratch/artifact/<rel>`) to the durable
/// session store via `@transcript.file_target` (supporting both project-bound
/// and standalone conversations), and pair other relative paths with the
/// active checkout root. Cloud transcripts accept only portable relative paths
/// and route session artifacts to `CloudFileScope::Artifact`.
fn ImageOwner::read_target(
  self : ImageOwner,
  path : String,
) -> ImageReadTarget? {
  match self.origin {
    HostOrigin(channel~, workspace~, standalone_store~, checkout~) => {
      if @resource.of_path(channel, path) is Some(target) {
        return Some(
          HostImageRead(channel, {
            max_bytes: Some(ImageMaxBytes),
            path: target.path,
            root: None,
          }),
        )
      }
      if @workspace_file_ref.parse(
          @workspace_file_ref.FenceLanguage,
          path,
          closed=true,
        )
        is Some(file) &&
        file.artifact_location() is Some(_) {
        guard @transcript.file_target(
            workspace,
            checkout,
            self.session,
            self.archived,
            path,
            standalone_store?,
          )
          is Some((root_uri, relative)) &&
          @resource.path_for(root_uri, channel) is Some(root_path) else {
          return None
        }
        return Some(
          HostImageRead(channel, {
            max_bytes: Some(ImageMaxBytes),
            path: relative,
            root: Some(root_path),
          }),
        )
      }
      guard checkout is Some(root) &&
        @resource.path_for(root, channel) is Some(root_path) else {
        return None
      }
      Some(
        HostImageRead(channel, {
          max_bytes: Some(ImageMaxBytes),
          path,
          root: Some(root_path),
        }),
      )
    }
    CloudOrigin(..) => {
      guard valid_cloud_session_id(self.session) &&
        @workspace_file_ref.parse(
          @workspace_file_ref.FenceLanguage,
          path,
          closed=true,
        )
        is Some(file) else {
        return None
      }
      let (relative, scope) = match file.artifact_path() {
        Some(relative) => (relative, @protocol.CloudFileScope::Artifact)
        None => (file.normalized_path(), @protocol.CloudFileScope::Workspace)
      }
      Some(CloudImageRead(session=self.session, path=relative, scope~))
    }
    NoOrigin => None
  }
}

///|
/// Read a bounded raster image from the owning Host or Cloud session.
fn ImageOwner::read_image(
  self : ImageOwner,
  target : ImageReadTarget,
  cloud_access : @cloud_client.Access?,
  path : String,
  emit : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
) -> @cmd.Cmd {
  match target {
    HostImageRead(channel, payload) =>
      @cmd.custom_cmd(scheduler => {
        @js.Promise::from_async(() => {
          let reply = @interop.bridge_request(
            channel, @commands.fs_read_file, payload,
          ) catch {
            _ => {
              scheduler.add(
                emit(ImageResolved(self, path, ImageReadUnavailable)),
              )
              return
            }
          }
          scheduler.add(
            emit(ImageResolved(self, path, image_read_result_from_reply(reply))),
          )
        })
        |> ignore
      })
    CloudImageRead(session~, path=relative, scope~) => {
      guard self.origin is CloudOrigin(epoch~, ..) &&
        cloud_access is Some(access) &&
        access.epoch == epoch else {
        return @cmd.none
      }
      @cmd.custom_cmd(scheduler => {
        let controller = fetches.map(scope => scope.start(path))
        let promise = @js_async.Promise::from_async(
          () => {
            defer (match (fetches, controller) {
              (Some(scope), Some(controller)) => scope.finish(path, controller)
              _ => ()
            })
            let result = try {
              match
                @cloud_client.read_file_if_changed(
                  access.token,
                  session,
                  relative,
                  allow_large=true,
                  max_wire_bytes=ImageMaxWireBytes,
                  scope~,
                ) {
                Some(reply) => image_read_result_from_reply(reply)
                None => ImageReadUnavailable
              }
            } catch {
              err =>
                if @async.is_being_cancelled() {
                  return
                } else {
                  match err {
                    @cloud_client.RequestError(Unauthorized) =>
                      ImageReadUnauthorized(access)
                    @cloud_client.RequestError(failure) =>
                      if is_retryable_cloud_image_failure(failure) {
                        ImageReadRetryable
                      } else {
                        ImageReadUnavailable
                      }
                    _ => ImageReadRetryable
                  }
                }
            }
            if @async.is_being_cancelled() {
              return
            }
            scheduler.add(emit(ImageResolved(self, path, result)))
          },
          abort_signal?=controller.map(controller => controller.signal()),
        )
        ignore_promise(promise)
      })
    }
  }
}
