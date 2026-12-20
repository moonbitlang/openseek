// Lazy, declarative Rabbita state & view for AST-addressed inline file excerpts
// (`openseek-file view`). Reuses `start_transcript_file_read` and
// `classify_file_read_failure` from `artifact_files.mbt` and pure Rabbita
// `@file_excerpt.render_excerpt_html` with zero imperative DOM mutation.

///|
const ExcerptMaxBytes : Int32 = 20 * 1024 * 1024

///|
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
priv enum ExcerptRenderState {
  ExcerptPending
  ExcerptReady(@file_excerpt.ExcerptContent)
  ExcerptError(String)
}

///|
#derive(Eq)
priv struct ExcerptStore {
  files : Map[String, ExcerptFileState]
  views : Map[String, ExcerptRenderState]
  visible : Map[String, @workspace_file_ref.FileExcerptRef]
}

///|
fn ExcerptStore::empty() -> ExcerptStore {
  { files: Map([]), views: Map([]), visible: Map([]), }
}

///|
fn excerpt_failure_message(
  failure : ArtifactFailure,
  locale : @i18n.Locale,
) -> String {
  match failure {
    Unavailable | PreviewUnavailable => ui(locale, ExcerptUnavailable)
    Oversized => ui(locale, ExcerptOversized)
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
fn ExcerptStore::extract_spec(
  self : ExcerptStore,
  owner : ArtifactOwner,
  spec_key : String,
  excerpt : @workspace_file_ref.FileExcerptRef,
  payload : @file_excerpt.ExcerptPayload,
  emit : @cmd.Emit[Msg],
) -> (ExcerptStore, @cmd.Cmd) {
  if self.views.contains(spec_key) {
    return (self, @cmd.none)
  }
  let views = self.views.copy()
  match @file_excerpt.extract_excerpt_sync(payload, excerpt) {
    Ok(Some(content)) => {
      views[spec_key] = ExcerptReady(content)
      ({ ..self, views, }, @cmd.none)
    }
    Err(err) => {
      views[spec_key] = ExcerptError(err)
      ({ ..self, views, }, @cmd.none)
    }
    Ok(None) => {
      views[spec_key] = ExcerptPending
      let cmd = @cmd.custom_cmd(scheduler => {
        let promise = @js_async.Promise::from_async(() => {
          let result = @file_excerpt.extract_excerpt_async(payload, excerpt)
          scheduler.add(emit(ExcerptExtracted(owner, spec_key, result)))
        })
        ignore_promise(promise)
      })
      ({ ..self, views, }, cmd)
    }
  }
}

///|
fn ExcerptStore::observe(
  self : ExcerptStore,
  owner : ArtifactOwner,
  cloud_access : @cloud_client.Access?,
  spec_key : String,
  excerpt : @workspace_file_ref.FileExcerptRef,
  request_id : Int32,
  emit : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
) -> (ExcerptStore, @cmd.Cmd, Bool) {
  let visible = self.visible.copy()
  visible[spec_key] = excerpt
  let next = { ..self, visible, }
  let reference = excerpt.file.path
  match next.files.get(reference) {
    Some(ReadyExcerpt(payload)) => {
      let (extracted, cmd) = next.extract_spec(
        owner, spec_key, excerpt, payload, emit,
      )
      (extracted, cmd, false)
    }
    Some(_) => (next, @cmd.none, false)
    None =>
      next.begin_read(
        owner,
        cloud_access,
        reference,
        request_id,
        emit,
        fetches?,
      )
  }
}

///|
fn ExcerptStore::begin_read(
  self : ExcerptStore,
  owner : ArtifactOwner,
  cloud_access : @cloud_client.Access?,
  reference : String,
  request_id : Int32,
  emit : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
) -> (ExcerptStore, @cmd.Cmd, Bool) {
  if self.files.contains(reference) {
    return (self, @cmd.none, false)
  }
  let files = self.files.copy()
  match
    start_transcript_file_read(
      owner,
      cloud_access,
      reference,
      max_bytes=ExcerptMaxBytes,
      max_wire_bytes=ExcerptMaxWireBytes,
      request_id~,
      emit~,
      fetches?,
      on_resolved=(o, id, r, res) => ExcerptResolved(o, id, r, res),
    ) {
    Ok(command) => {
      files[reference] = LoadingExcerpt(request_id)
      ({ ..self, files, }, command, true)
    }
    Err(failure) => {
      files[reference] = FailedExcerpt(failure)
      ({ ..self, files, }, @cmd.none, false)
    }
  }
}

///|
fn ExcerptStore::retry_read(
  self : ExcerptStore,
  owner : ArtifactOwner,
  cloud_access : @cloud_client.Access?,
  reference : String,
  request_id : Int32,
  emit : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
) -> (ExcerptStore, @cmd.Cmd, Bool) {
  guard self.files.get(reference) is Some(FailedExcerpt(failure)) &&
    failure.is_retryable() else {
    return (self, @cmd.none, false)
  }
  let files = self.files.copy()
  files.remove(reference)
  let views = self.views.copy()
  for key, spec in self.visible {
    if spec.file.path == reference {
      views.remove(key)
    }
  }
  { ..self, files, views, }.begin_read(
    owner,
    cloud_access,
    reference,
    request_id,
    emit,
    fetches?,
  )
}

///|
fn ExcerptStore::settle(
  self : ExcerptStore,
  owner : ArtifactOwner,
  reference : String,
  request_id : Int32,
  result : ArtifactReadResult,
  emit : @cmd.Emit[Msg],
) -> (ExcerptStore, @cmd.Cmd, @cloud_client.Access?) {
  guard self.files.get(reference) is Some(LoadingExcerpt(expected)) &&
    expected == request_id else {
    return (self, @cmd.none, None)
  }
  let files = self.files.copy()
  let mut unauthorized : @cloud_client.Access? = None
  let settled_payload : @file_excerpt.ExcerptPayload? = match result {
    ArtifactReply(@protocol.Content(content~, ..)) =>
      if utf8_byte_length_exceeds(content, ExcerptMaxBytes) {
        files[reference] = FailedExcerpt(Oversized)
        None
      } else {
        let payload = @file_excerpt.TextPayload(content)
        files[reference] = ReadyExcerpt(payload)
        Some(payload)
      }
    ArtifactReply(@protocol.BinaryContent(data_base64~, media_type~, ..)) =>
      if data_base64.length() > ExcerptMaxWireBytes {
        files[reference] = FailedExcerpt(Oversized)
        None
      } else {
        let payload = @file_excerpt.BinaryPayload(data_base64~, media_type~)
        files[reference] = ReadyExcerpt(payload)
        Some(payload)
      }
    other => {
      let (failure, expired) = classify_file_read_failure(other)
      unauthorized = expired
      files[reference] = FailedExcerpt(failure)
      None
    }
  }
  let mut store = { ..self, files, }
  let cmds : Array[@cmd.Cmd] = []
  if settled_payload is Some(payload) {
    for key, spec in store.visible {
      if spec.file.path == reference {
        let (next, cmd) = store.extract_spec(owner, key, spec, payload, emit)
        store = next
        cmds.push(cmd)
      }
    }
  }
  (store, @cmd.batch(cmds), unauthorized)
}

///|
fn ExcerptStore::settle_extracted(
  self : ExcerptStore,
  spec_key : String,
  result : Result[@file_excerpt.ExcerptContent, String],
) -> ExcerptStore {
  let views = self.views.copy()
  views[spec_key] = match result {
    Ok(content) => ExcerptReady(content)
    Err(err) => ExcerptError(err)
  }
  { ..self, views, }
}

///|
/// Pure declarative Rabbita view for an inline partial file excerpt.
fn excerpt_file_view(
  excerpt : @workspace_file_ref.FileExcerptRef,
  store : ExcerptStore,
  specs : Map[String, @workspace_file_ref.FileExcerptRef],
  locale : @i18n.Locale,
  open : @cmd.Emit[String],
  retry : @cmd.Emit[String],
  owner : ArtifactOwner,
) -> @html.Html {
  let file = excerpt.file
  let spec_key = excerpt.cache_key()
  specs[spec_key] = excerpt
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
  let (state_attr, resolved_loc, body_node) = match
    (store.files.get(file.path), store.views.get(spec_key)) {
    (Some(FailedExcerpt(failure)), _) => {
      let status_children : Array[@html.Html] = [
        @html.p(
          class="chat-excerpt-error",
          attrs=@html.Attrs::build()
            .attribute("role", "alert")
            .attribute("aria-live", "polite"),
          excerpt_failure_message(failure, locale),
        ),
      ]
      if failure.is_retryable() {
        status_children.push(
          @html.button(
            type_="button",
            class="chat-artifact-retry",
            attrs=@html.Attrs::build()
              .data_set("excerpt-retry", "")
              .aria_label("\{ui(locale, ArtifactRetry)} \{file.name}"),
            on_click=retry(file.path),
            ui(locale, ArtifactRetry),
          ),
        )
      }
      ("error", None, @html.div(class="chat-excerpt-status", status_children))
    }
    (_, Some(ExcerptReady(content))) =>
      (
        "ready",
        content.resolved_location(),
        @html.div(class="chat-excerpt-body", [
          @file_excerpt.render_excerpt_html(content),
        ]),
      )
    (_, Some(ExcerptError(_))) =>
      (
        "error",
        None,
        @html.div(class="chat-excerpt-status", [
          @html.p(
            class="chat-excerpt-error",
            attrs=@html.Attrs::build()
              .attribute("role", "alert")
              .attribute("aria-live", "polite"),
            ui(locale, ExcerptUnavailable),
          ),
        ]),
      )
    _ =>
      (
        "loading",
        None,
        @html.div(class="chat-excerpt-body", ([] : Array[@html.Html])),
      )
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
  let loc = match resolved_loc {
    Some(s) if !s.is_empty() => Some(s)
    _ => excerpt.location_label()
  }
  if loc is Some(text) && !text.is_empty() {
    meta_children.push(
      @html.span(
        class=if file.kind is (Spreadsheet | Code) {
          "chat-excerpt-loc is-mono"
        } else {
          "chat-excerpt-loc"
        },
        text,
      ),
    )
  }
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
  @html.div(
    class="chat-excerpt-card \{kind_class}",
    attrs=@html.Attrs::build()
      .role("region")
      .aria_label(file.name)
      .data_set("transcript-excerpt", file.path)
      .data_set("excerpt-key", spec_key)
      .data_set("excerpt-owner", owner_key)
      .data_set("excerpt-state", state_attr),
    [header, body_node],
  )
}

///|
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
  #|      const key = target.getAttribute("data-excerpt-key");
  #|      if (key) onExcerpt(key);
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
