// Lazy, bounded, AST-addressed inline partial file excerpts (`openseek-file view`).
// Reuses the transcript's Local + Cloud file-fetching owner/epoch/cancellation
// contract while supporting both UTF-8 text and Office/PDF/image binary payloads.

///|
const ExcerptMaxBytes : Int32 = 20 * 1024 * 1024

///|
/// Stream-level wire cap for Cloud base64 JSON envelopes (20 MiB raw ≈ 27 MiB base64).
const ExcerptMaxWireBytes : Int32 = 32 * 1024 * 1024

///|
#derive(Eq)
priv enum ExcerptFileState {
  LoadingExcerpt(Int32)
  ReadyExcerpt(@file_excerpt.ExcerptPayload)
  FailedExcerpt(ArtifactFailure)
}

///|
#derive(Eq)
priv struct ExcerptFileCache(Map[String, ExcerptFileState])

///|
fn ExcerptFileCache::empty() -> ExcerptFileCache {
  ExcerptFileCache(Map([]))
}

///|
fn excerpt_failure_message(
  failure : ArtifactFailure,
  locale : @i18n.Locale,
) -> String {
  match failure {
    Unavailable => ui(locale, ExcerptUnavailable)
    Oversized => ui(locale, ExcerptOversized)
    PreviewUnavailable => ui(locale, ExcerptUnavailable)
    ReadError(error) => error
    CloudError(err) => err.text(locale)
  }
}

///|
fn excerpt_kind_class(kind : @workspace_file_ref.FileKind) -> String {
  match kind {
    Spreadsheet => "spreadsheet"
    Document => "document"
    Presentation => "presentation"
    Image => "image"
    Pdf => "pdf"
    Archive => "archive"
    Code => "code"
    Text => "text"
    Generic => "generic"
  }
}

///|
/// Render the Rabbita-owned chrome for an inline partial file excerpt.
/// The header and Open button stay owned by VDOM (updating automatically on
/// locale changes), while `[data-excerpt-body]` stays empty in VDOM and is
/// populated after render via safe element creation + `textContent`.
fn excerpt_file_view(
  excerpt : @workspace_file_ref.FileExcerptRef,
  locale : @i18n.Locale,
  open : @cmd.Emit[String],
  owner : ArtifactOwner,
) -> @html.Html {
  let file = excerpt.file
  let owner_key = owner.key()
  let kind_class = excerpt_kind_class(file.kind)
  let open_target = excerpt.open_target()
  let open_title = match locale {
    SimplifiedChinese => "打开 \{file.name}"
    TraditionalChinese => "開啟 \{file.name}"
    Japanese => "\{file.name} を開く"
    English => "Open \{file.name}"
    Spanish => "Abrir \{file.name}"
  }
  let meta_children : Array[@html.Html] = [
    @html.span(
      class="chat-excerpt-glyph workspace-file-glyph \{kind_class}",
      attrs=@html.Attrs::build().aria_hidden("true"),
      @icons.codicon(@workspace_file_ref.file_icon_path(file.kind)),
    ),
    @html.span(class="chat-excerpt-name", title=file.path, file.name),
  ]
  if excerpt.caption is Some(caption) {
    meta_children.push(@html.span(class="chat-excerpt-caption", caption))
  }
  let initial_loc = excerpt.location_label().unwrap_or("")
  let mono_loc = file.kind is (Spreadsheet | Code)
  meta_children.push(
    @html.span(
      class=if mono_loc {
        "chat-excerpt-loc is-mono"
      } else {
        "chat-excerpt-loc"
      },
      style=if initial_loc.is_empty() { ["display:none"] } else { [] },
      attrs=@html.Attrs::build().data_set("excerpt-loc", ""),
      initial_loc,
    ),
  )
  let header = @html.div(class="chat-excerpt-header", [
    @html.button(
      type_="button",
      class="chat-excerpt-title-link",
      title=open_title,
      attrs=@html.Attrs::build()
        .data_set("context-file", file.path)
        .data_set("context-workspace-file", file.path),
      on_click=open(open_target),
      meta_children,
    ),
    @html.button(
      type_="button",
      class="chat-excerpt-open",
      title=open_title,
      attrs=@html.Attrs::build()
        .aria_label(open_title)
        .data_set("context-file", file.path)
        .data_set("context-workspace-file", file.path),
      on_click=open(open_target),
      @icons.icon(@icons.icon_link_external),
    ),
  ])
  let children : Map[String, @html.Html] = Map([
    ("header:\{owner_key}", header),
    (
      "body:\{owner_key}",
      @html.div(
        class="chat-excerpt-body",
        attrs=@html.Attrs::build().data_set("excerpt-body", ""),
        ([] : Array[@html.Html]),
      ),
    ),
    (
      "status:\{owner_key}",
      @html.div(
        class="chat-excerpt-status",
        style=["display:none"],
        attrs=@html.Attrs::build().data_set("excerpt-status", ""),
        [
          @html.p(
            class="chat-excerpt-error",
            attrs=@html.Attrs::build()
              .data_set("excerpt-error", "")
              .attribute("role", "alert")
              .attribute("aria-live", "polite"),
            "",
          ),
          @html.button(
            type_="button",
            class="chat-artifact-retry",
            style=["display:none"],
            attrs=@html.Attrs::build()
              .data_set("excerpt-retry", "")
              .aria_label("\{ui(locale, ArtifactRetry)} \{file.name}"),
            ui(locale, ArtifactRetry),
          ),
        ],
      ),
    ),
  ])
  @html.div(
    class="chat-excerpt-card \{kind_class}",
    attrs=@html.Attrs::build()
      .role("region")
      .aria_label(file.name)
      .data_set("transcript-excerpt", file.path)
      .data_set("excerpt-spec", excerpt.to_json().stringify())
      .data_set("excerpt-owner", owner_key)
      .data_set("excerpt-state", "loading"),
    children,
  )
}

///|
fn ExcerptFileCache::begin_read(
  self : ExcerptFileCache,
  owner : ArtifactOwner,
  cloud_access : @cloud_client.Access?,
  reference : String,
  request_id : Int32,
  emit : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
) -> (ExcerptFileCache, @cmd.Cmd, Bool) {
  if self.0.contains(reference) {
    return (self, @cmd.none, false)
  }
  let files = self.0.copy()
  match owner.origin {
    HostOrigin(channel~, workspace~, checkout~) => {
      guard @transcript.file_target(
          workspace,
          checkout,
          owner.session,
          owner.archived,
          reference,
        )
        is Some((root, path)) &&
        @resource.path_for(root, channel) is Some(root) else {
        files[reference] = FailedExcerpt(Unavailable)
        return (ExcerptFileCache(files), @cmd.none, false)
      }
      files[reference] = LoadingExcerpt(request_id)
      let command = @cmd.custom_cmd(scheduler => {
        @js.Promise::from_async(() => {
          let result = ArtifactReply(
            @interop.bridge_request(channel, @commands.fs_read_file, {
              path,
              root: Some(root),
              max_bytes: Some(ExcerptMaxBytes),
            }),
          ) catch {
            error => ArtifactHostError(error.to_string())
          }
          scheduler.add(
            emit(ExcerptResolved(owner, request_id, reference, result)),
          )
        })
        |> ignore
      })
      (ExcerptFileCache(files), command, true)
    }
    CloudOrigin(epoch~, ..) => {
      guard cloud_access is Some(access) &&
        access.epoch == epoch &&
        valid_cloud_session_id(owner.session) &&
        @workspace_file_ref.parse(
          @workspace_file_ref.FenceLanguage,
          reference,
          closed=true,
        )
        is Some(file) else {
        files[reference] = FailedExcerpt(Unavailable)
        return (ExcerptFileCache(files), @cmd.none, false)
      }
      let (path, scope) = match file.artifact_path() {
        Some(relative) => (relative, @protocol.CloudFileScope::Artifact)
        None => (file.normalized_path(), @protocol.CloudFileScope::Workspace)
      }
      files[reference] = LoadingExcerpt(request_id)
      let command = @cmd.custom_cmd(scheduler => {
        let controller = fetches.map(scope => scope.start(reference))
        let promise = @js_async.Promise::from_async(
          () => {
            defer (match (fetches, controller) {
              (Some(scope), Some(controller)) =>
                scope.finish(reference, controller)
              _ => ()
            })
            let result = ArtifactReply(
              @cloud_client.read_file(
                access.token,
                owner.session,
                path,
                allow_large=true,
                max_wire_bytes=ExcerptMaxWireBytes,
                scope~,
              ),
            ) catch {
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
              emit(ExcerptResolved(owner, request_id, reference, result)),
            )
          },
          abort_signal?=controller.map(controller => controller.signal()),
        )
        ignore_promise(promise)
      })
      (ExcerptFileCache(files), command, true)
    }
    NoOrigin => {
      files[reference] = FailedExcerpt(Unavailable)
      (ExcerptFileCache(files), @cmd.none, false)
    }
  }
}

///|
fn ExcerptFileCache::retry_read(
  self : ExcerptFileCache,
  owner : ArtifactOwner,
  cloud_access : @cloud_client.Access?,
  reference : String,
  request_id : Int32,
  emit : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
) -> (ExcerptFileCache, @cmd.Cmd, Bool) {
  guard self.0.get(reference) is Some(FailedExcerpt(failure)) &&
    failure.is_retryable() else {
    return (self, @cmd.none, false)
  }
  let files = self.0.copy()
  files.remove(reference)
  ExcerptFileCache(files).begin_read(
    owner,
    cloud_access,
    reference,
    request_id,
    emit,
    fetches?,
  )
}

///|
fn ExcerptFileCache::settle(
  self : ExcerptFileCache,
  reference : String,
  request_id : Int32,
  result : ArtifactReadResult,
) -> (ExcerptFileCache, @cloud_client.Access?) {
  guard self.0.get(reference) is Some(LoadingExcerpt(expected)) &&
    expected == request_id else {
    return (self, None)
  }
  let files = self.0.copy()
  let mut unauthorized : @cloud_client.Access? = None
  files[reference] = match result {
    ArtifactReply(@protocol.Content(content~, ..)) =>
      if utf8_byte_length_exceeds(content, ExcerptMaxBytes) {
        FailedExcerpt(Oversized)
      } else {
        ReadyExcerpt(@file_excerpt.TextPayload(content))
      }
    ArtifactReply(@protocol.BinaryContent(data_base64~, media_type~, ..)) =>
      if data_base64.length() > ExcerptMaxWireBytes {
        FailedExcerpt(Oversized)
      } else {
        ReadyExcerpt(@file_excerpt.BinaryPayload(data_base64~, media_type~))
      }
    ArtifactReply(@protocol.Oversized) => FailedExcerpt(Oversized)
    ArtifactReply(@protocol.Binary) => FailedExcerpt(PreviewUnavailable)
    ArtifactHostError(error) => FailedExcerpt(ReadError(error))
    ArtifactCloudError(Unauthorized, access) => {
      unauthorized = Some(access)
      FailedExcerpt(CloudError(Unauthorized))
    }
    ArtifactCloudError(Http(413), _) => FailedExcerpt(Oversized)
    ArtifactCloudError(Http(404), _) => FailedExcerpt(Unavailable)
    ArtifactCloudError(Busy, _) => FailedExcerpt(CloudError(Http(409)))
    ArtifactCloudError(Http(code), _) => {
      let failure = CloudError(Http(code))
      if failure.is_retryable() {
        FailedExcerpt(failure)
      } else {
        FailedExcerpt(Unavailable)
      }
    }
    ArtifactCloudError(failure, _) => FailedExcerpt(CloudError(failure))
  }
  (ExcerptFileCache(files), unauthorized)
}

///|
fn show_excerpt_error(
  card : @dom.Element,
  message : String,
  retryable~ : Bool,
) -> Unit {
  card.set_attribute("data-excerpt-state", "error")
  if card.query_selector("[data-excerpt-body]") is Some(body) {
    set_display(body, "none")
  }
  if card.query_selector("[data-excerpt-status]") is Some(status) {
    set_display(status, "")
  }
  if card.query_selector("[data-excerpt-error]") is Some(note) {
    set_text_content(note, message)
  }
  if card.query_selector("[data-excerpt-retry]") is Some(retry) {
    retry.remove_attribute("disabled")
    set_display(retry, if retryable { "" } else { "none" })
  }
}

///|
fn show_excerpt_ready(
  card : @dom.Element,
  body : @dom.Element,
  content : @file_excerpt.ExcerptContent,
) -> Unit {
  @file_excerpt.render_excerpt_to_dom(body, content)
  set_display(body, "")
  card.set_attribute("data-excerpt-state", "ready")
  if card.query_selector("[data-excerpt-status]") is Some(status) {
    set_display(status, "none")
  }
  let resolved_loc = match content {
    Document(resolved_location~, ..)
    | Code(resolved_location~, ..)
    | Sheet(resolved_location~, ..) => resolved_location
    Image(..) => None
  }
  if resolved_loc is Some(loc) &&
    !loc.is_empty() &&
    card.query_selector("[data-excerpt-loc]") is Some(badge) {
    set_text_content(badge, loc)
    set_display(badge, "")
  }
}

///|
fn settle_excerpt_cards(
  reference : String,
  state : ExcerptFileState,
  owner : String,
  locale : @i18n.Locale,
) -> Unit {
  for node in @dom.document().query_selector_all("[data-transcript-excerpt]") {
    guard node.get_attribute("data-transcript-excerpt") == Some(reference) &&
      node.get_attribute("data-excerpt-owner") == Some(owner) &&
      node.query_selector("[data-excerpt-body]") is Some(body) else {
      continue
    }
    match state {
      LoadingExcerpt(_) =>
        if node.get_attribute("data-excerpt-state") == Some("error") {
          if node.query_selector("[data-excerpt-retry]") is Some(retry) {
            retry.set_attribute("disabled", "")
          }
        } else {
          node.set_attribute("data-excerpt-state", "loading")
        }
      FailedExcerpt(failure) => {
        node.remove_attribute("data-excerpt-settled")
        show_excerpt_error(
          node,
          excerpt_failure_message(failure, locale),
          retryable=failure.is_retryable(),
        )
      }
      ReadyExcerpt(payload) => {
        if node.get_attribute("data-excerpt-settled") == Some(owner) ||
          node.get_attribute("data-excerpt-settled") == Some("\{owner}:pdf") {
          continue
        }
        guard node
          .get_attribute("data-excerpt-spec")
          .bind(@workspace_file_ref.parse_view_json)
          is Some(spec) else {
          node.set_attribute("data-excerpt-settled", owner)
          show_excerpt_error(
            node,
            ui(locale, ExcerptUnavailable),
            retryable=false,
          )
          continue
        }
        match @file_excerpt.extract_excerpt_sync(payload, spec) {
          Ok(Some(content)) => {
            node.set_attribute("data-excerpt-settled", owner)
            show_excerpt_ready(node, body, content)
          }
          Err(_) => {
            node.set_attribute("data-excerpt-settled", owner)
            show_excerpt_error(
              node,
              ui(locale, ExcerptUnavailable),
              retryable=false,
            )
          }
          Ok(None) => {
            // Asynchronous single-page PDF extraction.
            node.set_attribute("data-excerpt-settled", "\{owner}:pdf")
            node.set_attribute("data-excerpt-state", "loading")
            let promise = @js_async.Promise::from_async(() => {
              let result = @file_excerpt.extract_excerpt_async(payload, spec)
              guard node.get_is_connected() &&
                node.get_attribute("data-excerpt-owner") == Some(owner) else {
                return
              }
              node.set_attribute("data-excerpt-settled", owner)
              match result {
                Ok(content) => show_excerpt_ready(node, body, content)
                Err(_) =>
                  show_excerpt_error(
                    node,
                    ui(locale, ExcerptUnavailable),
                    retryable=false,
                  )
              }
            })
            ignore_promise(promise)
          }
        }
      }
    }
  }
}

///|
fn sync_excerpt_errors(
  files : ExcerptFileCache,
  owner : String,
  locale : @i18n.Locale,
) -> Unit {
  for node in @dom.document().query_selector_all("[data-transcript-excerpt]") {
    guard node.get_attribute("data-excerpt-owner") == Some(owner) &&
      node.get_attribute("data-transcript-excerpt") is Some(reference) &&
      files.0.get(reference) is Some(FailedExcerpt(failure)) else {
      continue
    }
    show_excerpt_error(
      node,
      excerpt_failure_message(failure, locale),
      retryable=failure.is_retryable(),
    )
  }
}

///|
fn ExcerptFileCache::apply_after_render(
  self : ExcerptFileCache,
  owner : ArtifactOwner,
  context~ : () -> ArtifactHostContext,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      let host = context()
      let key = owner.key()
      for reference, state in self.0 {
        settle_excerpt_cards(reference, state, key, host.locale)
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// Create a viewport observer with a 240px preload margin so excerpts fetch
/// lazily as they approach visibility without loading off-screen history.
// language = javascript
extern "js" fn create_excerpt_observer(
  on_excerpt : (String) -> Unit,
) -> @dom.IntersectionObserver =
  #|onExcerpt => new IntersectionObserver(
  #|  (entries, observer) => {
  #|    for (const entry of entries) {
  #|      if (!entry.isIntersecting) continue;
  #|      const target = entry.target;
  #|      observer.unobserve(target);
  #|      const path = target.getAttribute("data-transcript-excerpt");
  #|      if (path) onExcerpt(path);
  #|    }
  #|  },
  #|  { rootMargin: "240px 0px" },
  #|)

///|
fn observe_transcript_excerpts(
  observer : @dom.IntersectionObserver,
  transcript : @dom.Element,
) -> Unit {
  for card in transcript.query_selector_all("[data-transcript-excerpt]") {
    let owner = card.get_attribute("data-excerpt-owner").unwrap_or("")
    if card.get_attribute("data-excerpt-observed-owner") == Some(owner) {
      continue
    }
    card.set_attribute("data-excerpt-observed-owner", owner)
    observer.observe(card)
  }
}

///|
fn excerpt_retry_listener(retry : (String, String) -> Unit) -> () -> Unit {
  let click : @dom.Listener = event => {
    guard event_is_trusted(event) && event.target().to_element() is Some(target) else {
      return
    }
    guard target.closest("#transcript [data-excerpt-retry]") is Some(button) &&
      button.closest("[data-transcript-excerpt]") is Some(card) &&
      card.get_attribute("data-excerpt-owner") is Some(owner) &&
      card.get_attribute("data-transcript-excerpt") is Some(reference) else {
      return
    }
    retry(owner, reference)
  }
  let doc_target = @dom.document().as_event_target()
  @dom.document().add_event_listener("click", click)
  () => doc_target.remove_event_listener("click", click)
}
