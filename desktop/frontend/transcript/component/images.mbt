// Lazy, bounded image projection for transcript Markdown paths and deferred
// durable session tool-result images. The durable transcript keeps only the
// reference; this component cache holds display data for the conversation
// currently mounted in the page.

///|
#derive(Eq, Hash)
priv enum ImageRequest {
  WorkspacePath(String)
  SessionPart(sequence~ : Int32, part_index~ : Int32)
}

///|
fn session_image_attr(sequence~ : Int32, part_index~ : Int32) -> String {
  "\{sequence}:\{part_index}"
}

///|
fn parse_session_image_attr(raw : String) -> (Int32, Int32)? {
  guard raw.split_once(":") is Some((seq_str, part_str)) else { return None }
  let sequence = @string.parse_int(seq_str) catch { _ => return None }
  let part_index = @string.parse_int(part_str) catch { _ => return None }
  guard sequence > 0 && part_index >= 0 else { return None }
  Some((sequence, part_index))
}

///|
fn transcript_image_observer(
  on_image : (ImageRequest) -> Unit,
) -> @dom.IntersectionObserver {
  @dom.IntersectionObserver::new((entries, observer) => {
    for entry in entries {
      if !image_entry_intersects(entry) {
        continue
      }
      let target = image_entry_target(entry)
      observer.unobserve(target)
      if target.get_attribute("data-session-image") is Some(raw) &&
        parse_session_image_attr(raw) is Some((sequence, part_index)) {
        on_image(SessionPart(sequence~, part_index~))
      } else if target.get_attribute("data-transcript-image") is Some(path) &&
        path != "" {
        on_image(WorkspacePath(path))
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
  for
    image in transcript.query_selector_all(
      "img[data-transcript-image], img[data-session-image]",
    ) {
    observer.observe(image)
  }
}

///|
#derive(Eq)
priv enum LocalImageState {
  ImageLoading
  ImageReady(String)
  ImageUnavailable
}

///|
#derive(Eq)
priv struct ImageOwner {
  channel : @interop.ChannelId?
  // Session remains frontend identity for workspace reads and is sent along
  // with workspace/archived when resolving deferred durable session images.
  session : String
  workspace : String?
  archived : Bool
  root : @common.Uri?
}

///|
#derive(Eq)
priv struct ImageCache(Map[ImageRequest, LocalImageState])

///|
priv enum ImageReadResult {
  ImageReadReady(String)
  ImageReadUnavailable
}

///|
fn Input::image_owner(self : Input) -> ImageOwner {
  let workspace = match (self.focused, self.current_project) {
    (Some(channel), Some(project)) => @resource.path_for(project, channel)
    _ => None
  }
  {
    channel: self.focused,
    session: self.active_session,
    workspace,
    archived: self.archived,
    root: self.root,
  }
}

///|
fn ImageCache::empty() -> ImageCache {
  ImageCache(Map([]))
}

///|
/// Start at most one in-flight read for a workspace path or deferred session
/// image in this conversation. Immutable session images stay cached once
/// settled; a workspace path waits while the root is unresolved and re-reads if
/// its DOM node is recreated after settlement.
fn ImageCache::begin_read(
  self : ImageCache,
  owner : ImageOwner,
  request : ImageRequest,
  emit : @cmd.Emit[Msg],
) -> (ImageCache, @cmd.Cmd) {
  match request {
    WorkspacePath(path) => {
      guard owner.read_target(path) is Some(target) else {
        return (self, @cmd.none)
      }
      if self.0.get(request) is Some(ImageLoading) {
        return (self, @cmd.none)
      }
      let entries = self.0.copy()
      entries[request] = ImageLoading
      (ImageCache(entries), owner.read_image(target, request, emit))
    }
    SessionPart(sequence~, part_index~) => {
      guard owner.channel is Some(_) && !owner.session.is_empty() else {
        return (self, @cmd.none)
      }
      if self.0.get(request) is Some(_) {
        return (self, @cmd.none)
      }
      let entries = self.0.copy()
      entries[request] = ImageLoading
      (
        ImageCache(entries),
        owner.read_session_image(sequence~, part_index~, request, emit),
      )
    }
  }
}

///|
/// Apply cached results after Rabbita has reconciled transcript DOM. The
/// renderer intentionally keeps lazy image bytes out of `src`; this command
/// fills a recognized data URL or settles the node as alt text. Reapplying is
/// cheap and repairs nodes replaced by a later streaming render.
fn ImageCache::apply_after_render(self : ImageCache) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      for request, state in self.0 {
        match state {
          ImageReady(source) => settle_transcript_image(request, Some(source))
          ImageUnavailable => settle_transcript_image(request, None)
          ImageLoading => ()
        }
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// Remove the pending marker after either a successful read or a failure so
/// the viewport observer does not keep retrying an unavailable image.
fn settle_transcript_image(request : ImageRequest, source : String?) -> Unit {
  let (selector, attr, expected) = match request {
    WorkspacePath(path) =>
      ("img[data-transcript-image]", "data-transcript-image", path)
    SessionPart(sequence~, part_index~) =>
      (
        "img[data-session-image]",
        "data-session-image",
        session_image_attr(sequence~, part_index~),
      )
  }
  for image in @dom.document().query_selector_all(selector) {
    if image.get_attribute(attr) != Some(expected) {
      continue
    }
    image.remove_attribute(attr)
    image_class_toggle(image, "pending", false)
    match source {
      Some(source) => image.set_attribute("src", source)
      None => image_class_toggle(image, "unavailable", true)
    }
  }
}

///|
test "image cache starts one read and settles only the pending entry" {
  let owner : ImageOwner = {
    channel: Some(@interop.Local),
    session: "chat",
    workspace: Some("/work"),
    archived: false,
    root: @resource.of_path(@interop.Local, "/work"),
  }
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let req = WorkspacePath("image.png")
  let (loading, _) = ImageCache::empty().begin_read(owner, req, emit)
  assert_true(loading.0.get(req) is Some(ImageLoading))
  let (duplicate, _) = loading.begin_read(owner, req, emit)
  assert_eq(duplicate.0.length(), 1)
  let ready = duplicate.settle(
    req,
    ImageReadReady("data:image/png;base64,iVBORw0KGgo="),
  )
  assert_true(
    ready.0.get(req) is Some(ImageReady("data:image/png;base64,iVBORw0KGgo=")),
  )
  // A late duplicate result cannot replace the already-settled display data.
  let unchanged = ready.settle(req, ImageReadUnavailable)
  assert_true(unchanged == ready)
  // A marker emitted after settlement represents a new or recreated image
  // node, so it must start a fresh read instead of projecting stale bytes.
  let (refreshed, _) = ready.begin_read(owner, req, emit)
  assert_true(refreshed.0.get(req) is Some(ImageLoading))
}

///|
test "deferred session images stay cached once settled" {
  let owner : ImageOwner = {
    channel: Some(@interop.Local),
    session: "chat",
    workspace: Some("/work"),
    archived: false,
    root: @resource.of_path(@interop.Local, "/work"),
  }
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let req = SessionPart(sequence=4, part_index=1)
  let (loading, _) = ImageCache::empty().begin_read(owner, req, emit)
  assert_true(loading.0.get(req) is Some(ImageLoading))
  let ready = loading.settle(
    req,
    ImageReadReady("data:image/png;base64,iVBORw0KGgo="),
  )
  let (reused, _) = ready.begin_read(owner, req, emit)
  assert_true(
    reused.0.get(req) is Some(ImageReady("data:image/png;base64,iVBORw0KGgo=")),
  )
  assert_eq(
    parse_session_image_attr(session_image_attr(sequence=4, part_index=1)),
    Some((4, 1)),
  )
  assert_eq(parse_session_image_attr("0:1"), None)
  assert_eq(parse_session_image_attr("4:-1"), None)
}

///|
test "image read targets preserve absolute or rooted-relative paths" {
  guard @resource.of_path(@interop.Local, "/work/project") is Some(root) else {
    fail("expected an absolute resource root")
  }
  let owner : ImageOwner = {
    channel: Some(@interop.Local),
    session: "chat",
    workspace: Some("/work/project"),
    archived: false,
    root: Some(root),
  }
  assert_eq(
    owner.read_target("../image.png"),
    Some({ max_bytes: None, path: "../image.png", root: Some("/work/project"), }),
  )
  assert_eq(
    owner.read_target("/Users/me/image.png"),
    Some({ max_bytes: None, path: "/Users/me/image.png", root: None, }),
  )
  let unresolved : ImageOwner = { ..owner, root: None, }
  assert_eq(unresolved.read_target("../image.png"), None)
}

///|
fn ImageCache::settle(
  self : ImageCache,
  request : ImageRequest,
  result : ImageReadResult,
) -> ImageCache {
  guard self.0.get(request) is Some(ImageLoading) else { return self }
  let entries = self.0.copy()
  entries[request] = match result {
    ImageReadReady(source) => ImageReady(source)
    ImageReadUnavailable => ImageUnavailable
  }
  ImageCache(entries)
}

///|
/// Preserve an absolute Markdown path as-is, or pair a relative path with the
/// explicit absolute root owned by this channel. The frontend never joins the
/// two strings; the owning host validates and resolves the pair.
fn ImageOwner::read_target(
  self : ImageOwner,
  path : String,
) -> @protocol.ReadFilePayload? {
  guard self.channel is Some(channel) else { return None }
  if @resource.of_path(channel, path) is Some(target) {
    return Some({ max_bytes: None, path: target.path, root: None, })
  }
  guard self.root is Some(root) &&
    @resource.path_for(root, channel) is Some(root_path) else {
    return None
  }
  Some({ max_bytes: None, path, root: Some(root_path), })
}

///|
/// Read through the ordinary filesystem command. The request carries either an
/// absolute path or a relative path with its explicit root; the host resolves
/// that address, enforces the shared limit, and recognizes raster signatures.
fn ImageOwner::read_image(
  self : ImageOwner,
  target : @protocol.ReadFilePayload,
  request : ImageRequest,
  emit : @cmd.Emit[Msg],
) -> @cmd.Cmd {
  guard self.channel is Some(channel) else { return @cmd.none }
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel, @commands.fs_read_file, target,
      ) catch {
        _ => {
          scheduler.add(
            emit(ImageResolved(self, request, ImageReadUnavailable)),
          )
          return
        }
      }
      let result = match reply {
        @protocol.BinaryContent(data_base64~, media_type~, ..) =>
          ImageReadReady("data:\{media_type};base64,\{data_base64}")
        @protocol.Binary | @protocol.Oversized | @protocol.Content(..) =>
          ImageReadUnavailable
      }
      scheduler.add(emit(ImageResolved(self, request, result)))
    })
    |> ignore
  })
}

///|
/// Resolve one deferred image part from the owning host's durable session
/// record without decoding or re-encoding base64 on the JS main thread.
fn ImageOwner::read_session_image(
  self : ImageOwner,
  sequence~ : Int32,
  part_index~ : Int32,
  request : ImageRequest,
  emit : @cmd.Emit[Msg],
) -> @cmd.Cmd {
  guard self.channel is Some(channel) else { return @cmd.none }
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel,
        @commands.session_read_image,
        {
          session: self.session,
          workspace: self.workspace,
          archived: self.archived,
          sequence,
          part_index,
        },
      ) catch {
        _ => {
          scheduler.add(
            emit(ImageResolved(self, request, ImageReadUnavailable)),
          )
          return
        }
      }
      scheduler.add(
        emit(
          ImageResolved(
            self,
            request,
            ImageReadReady(
              "data:\{reply.media_type};base64,\{reply.data_base64}",
            ),
          ),
        ),
      )
    })
    |> ignore
  })
}
