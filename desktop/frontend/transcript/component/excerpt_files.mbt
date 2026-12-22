// Lazy, declarative Rabbita state & view for AST-addressed inline file excerpts
// (`openseek-file view`). Reuses `start_transcript_file_read`,
// `classify_file_read_failure`, `@markdown.workspace_file_kind_class`,
// `@markdown.open_file_title`, and `@file_excerpt.render_excerpt_html`.

///|
const ExcerptMaxBytes : Int32 = 20 * 1024 * 1024

///|
const ExcerptMaxWireBytes : Int32 = 32 * 1024 * 1024

///|
const ExcerptMaxBase64Chars : Int32 = (ExcerptMaxBytes + 2) / 3 * 4

///|
#derive(Eq)
priv enum ExcerptFileState {
  LoadingExcerpt(Int32)
  RevalidatingExcerpt(Int32, @file_excerpt.ExcerptPayload, sig~ : String)
  ReadyExcerpt(@file_excerpt.ExcerptPayload, sig~ : String)
  FailedExcerpt(ArtifactFailure)
}

///|
#derive(Eq)
priv enum ExcerptRenderState {
  ExcerptPending(Int32)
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
fn ExcerptStore::extract_spec(
  self : ExcerptStore,
  owner : ArtifactOwner,
  extract_id : Int32,
  spec_key : String,
  excerpt : @workspace_file_ref.FileExcerptRef,
  payload : @file_excerpt.ExcerptPayload,
  emit : @cmd.Emit[Msg],
  force~ : Bool = false,
) -> (ExcerptStore, @cmd.Cmd, Bool) {
  if !force &&
    self.views.get(spec_key) is Some(ExcerptReady(_) | ExcerptPending(_)) {
    return (self, @cmd.none, false)
  }
  let views = self.views.copy()
  match @file_excerpt.extract_excerpt_sync(payload, excerpt) {
    Ok(Some(content)) => {
      views[spec_key] = ExcerptReady(content)
      ({ ..self, views, }, @cmd.none, false)
    }
    Err(err) => {
      views[spec_key] = ExcerptError(err)
      ({ ..self, views, }, @cmd.none, false)
    }
    Ok(None) => {
      views[spec_key] = ExcerptPending(extract_id)
      let cmd = @cmd.custom_cmd(scheduler => {
        let promise = @js_async.Promise::from_async(() => {
          let result = @file_excerpt.extract_excerpt_async(payload, excerpt)
          scheduler.add(
            emit(ExcerptExtracted(owner, extract_id, spec_key, result)),
          )
        })
        catch_excerpt_promise(promise, () => {
          scheduler.add(
            emit(
              ExcerptExtracted(
                owner,
                extract_id,
                spec_key,
                Err("Failed to extract excerpt"),
              ),
            ),
          )
        })
      })
      ({ ..self, views, }, cmd, true)
    }
  }
}

///|
fn ExcerptStore::fetch(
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
    Ok(cmd) => {
      files[reference] = LoadingExcerpt(request_id)
      ({ ..self, files, }, cmd, true)
    }
    Err(failure) => {
      files[reference] = FailedExcerpt(failure)
      ({ ..self, files, }, @cmd.none, false)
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
  match next.files.get(excerpt.file.path) {
    Some(ReadyExcerpt(payload, ..)) =>
      next.extract_spec(owner, request_id, spec_key, excerpt, payload, emit)
    Some(_) => (next, @cmd.none, false)
    None =>
      next.fetch(
        owner,
        cloud_access,
        excerpt.file.path,
        request_id,
        emit,
        fetches?,
      )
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
  { ..self, files, views, }.fetch(
    owner,
    cloud_access,
    reference,
    request_id,
    emit,
    fetches?,
  )
}

///|
fn ExcerptStore::invalidate(
  self : ExcerptStore,
  owner : ArtifactOwner,
  cloud_access : @cloud_client.Access?,
  next_request_id : Int32,
  emit : @cmd.Emit[Msg],
  fetches? : ArtifactFetchScope,
) -> (ExcerptStore, @cmd.Cmd, Int32) {
  if self.files.is_empty() {
    return (self, @cmd.none, next_request_id)
  }
  let visible_paths : Map[String, Unit] = Map([])
  for _, spec in self.visible {
    visible_paths[spec.file.path] = ()
  }
  let files = self.files.copy()
  let views = self.views.copy()
  let cmds : Array[@cmd.Cmd] = []
  let mut req_id = next_request_id
  for reference, state in self.files {
    if state is FailedExcerpt(CloudError(Unauthorized)) {
      continue
    }
    if fetches is Some(scope) {
      scope.abort(reference)
    }
    if !visible_paths.contains(reference) {
      // Unobserved paths hold no active visible specs; drop their cached file
      // state so any future observation fetches fresh content.
      files.remove(reference)
      continue
    }
    let previous = match state {
      ReadyExcerpt(payload, sig~) | RevalidatingExcerpt(_, payload, sig~) =>
        Some((payload, sig))
      LoadingExcerpt(_) | FailedExcerpt(_) => None
    }
    let cached_sig = previous.bind(pair => {
      if pair.1.is_empty() {
        None
      } else {
        Some(pair.1)
      }
    })
    match
      start_transcript_file_read(
        owner,
        cloud_access,
        reference,
        max_bytes=ExcerptMaxBytes,
        max_wire_bytes=ExcerptMaxWireBytes,
        request_id=req_id,
        emit~,
        fetches?,
        cached_sig?,
        on_resolved=(o, id, r, res) => ExcerptResolved(o, id, r, res),
      ) {
      Ok(cmd) => {
        files[reference] = match previous {
          Some((payload, sig)) => RevalidatingExcerpt(req_id, payload, sig~)
          None => LoadingExcerpt(req_id)
        }
        req_id += 1
        cmds.push(cmd)
      }
      Err(failure) => {
        files[reference] = FailedExcerpt(failure)
        for key, spec in self.visible {
          if spec.file.path == reference {
            views.remove(key)
          }
        }
      }
    }
  }
  ({ ..self, files, views, }, @cmd.batch(cmds), req_id)
}

///|
fn ExcerptStore::settle(
  self : ExcerptStore,
  owner : ArtifactOwner,
  reference : String,
  request_id : Int32,
  next_extract_id : Int32,
  result : ArtifactReadResult,
  emit : @cmd.Emit[Msg],
) -> (ExcerptStore, @cmd.Cmd, Int32, @cloud_client.Access?) {
  let previous = match self.files.get(reference) {
    Some(LoadingExcerpt(expected)) if expected == request_id => None
    Some(RevalidatingExcerpt(expected, prev, sig~)) if expected == request_id =>
      Some((prev, sig))
    _ => return (self, @cmd.none, next_extract_id, None)
  }
  let files = self.files.copy()
  let views = self.views.copy()
  let mut unauthorized : @cloud_client.Access? = None
  let settled : @file_excerpt.ExcerptPayload? = match result {
    ArtifactUnchanged =>
      match previous {
        Some((prev, sig)) => {
          files[reference] = ReadyExcerpt(prev, sig~)
          Some(prev)
        }
        None => {
          files[reference] = FailedExcerpt(PreviewUnavailable)
          None
        }
      }
    ArtifactReply(@protocol.Content(content~, sig~, ..)) =>
      if utf8_byte_length_exceeds(content, ExcerptMaxBytes) {
        files[reference] = FailedExcerpt(Oversized)
        None
      } else {
        let p = @file_excerpt.TextPayload(content)
        files[reference] = ReadyExcerpt(p, sig~)
        Some(p)
      }
    ArtifactReply(@protocol.BinaryContent(data_base64~, media_type~, sig~)) =>
      if data_base64.length() > ExcerptMaxBase64Chars {
        files[reference] = FailedExcerpt(Oversized)
        None
      } else {
        let p = @file_excerpt.BinaryPayload(data_base64~, media_type~)
        files[reference] = ReadyExcerpt(p, sig~)
        Some(p)
      }
    other => {
      let (failure, expired) = classify_file_read_failure(other)
      unauthorized = expired
      files[reference] = FailedExcerpt(failure)
      None
    }
  }
  if settled is None {
    for key, spec in self.visible {
      if spec.file.path == reference {
        views.remove(key)
      }
    }
  }
  let mut store = { ..self, files, views, }
  let cmds : Array[@cmd.Cmd] = []
  let mut cur_extract_id = next_extract_id
  if settled is Some(payload) {
    let payload_changed = previous is Some((prev, _)) && prev != payload
    for key, spec in store.visible {
      if spec.file.path == reference {
        let (next, cmd, started_async) = store.extract_spec(
          owner,
          cur_extract_id,
          key,
          spec,
          payload,
          emit,
          force=payload_changed,
        )
        store = next
        if started_async {
          cur_extract_id += 1
        }
        cmds.push(cmd)
      }
    }
  }
  (store, @cmd.batch(cmds), cur_extract_id, unauthorized)
}

///|
fn ExcerptStore::settle_extracted(
  self : ExcerptStore,
  extract_id : Int32,
  spec_key : String,
  result : Result[@file_excerpt.ExcerptContent, String],
) -> ExcerptStore {
  guard self.views.get(spec_key) is Some(ExcerptPending(expected)) &&
    expected == extract_id else {
    return self
  }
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
  let kind_class = @markdown.workspace_file_kind_class(file.kind)
  let open_title = @markdown.open_file_title(locale, file.name)
  let (state_attr, ready_content, body_node) = match
    (store.files.get(file.path), store.views.get(spec_key)) {
    (Some(FailedExcerpt(failure)), _) => {
      let kids : Array[@html.Html] = [
        @html.p(
          class="chat-excerpt-error",
          attrs=@html.Attrs::build()
            .attribute("role", "alert")
            .attribute("aria-live", "polite"),
          excerpt_failure_message(failure, locale),
        ),
      ]
      if failure.is_retryable() {
        kids.push(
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
      ("error", None, @html.div(class="chat-excerpt-status", kids))
    }
    (
      Some(ReadyExcerpt(_, ..) | RevalidatingExcerpt(_, _, ..)),
      Some(ExcerptReady(content)),
    ) =>
      (
        "ready",
        Some(content),
        @html.div(
          class="chat-excerpt-body",
          attrs=@html.Attrs::build().tabindex(0),
          [@file_excerpt.render_excerpt_html(content)],
        ),
      )
    (
      Some(ReadyExcerpt(_, ..) | RevalidatingExcerpt(_, _, ..)),
      Some(ExcerptError(_)),
    ) =>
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
  let open_target = @file_excerpt.open_target(excerpt, content?=ready_content)
  let content_loc = ready_content.bind(c => c.location())
  let meta : Array[@html.Html] = [
    @html.span(
      class="chat-excerpt-glyph workspace-file-glyph \{kind_class}",
      attrs=@html.Attrs::build().aria_hidden("true"),
      @icons.codicon(@workspace_file_ref.file_icon_path(file.kind)),
    ),
    @html.span(class="chat-excerpt-name", title=file.path, file.name),
  ]
  if excerpt.caption is Some(caption) {
    meta.push(@html.span(class="chat-excerpt-caption", title=caption, caption))
  }
  let loc = match content_loc {
    Some(_) => content_loc
    None => @file_excerpt.initial_location(excerpt)
  }
  if loc is Some(location) {
    let label = @file_excerpt.format_location(locale, location)
    meta.push(@html.span(class="chat-excerpt-loc", title=label, label))
  }
  let ctx_attrs = @html.Attrs::build()
    .data_set("context-file", file.path)
    .data_set("context-workspace-file", file.path)
  @html.div(
    class="chat-excerpt-card \{kind_class}",
    attrs=@html.Attrs::build()
      .role("region")
      .aria_label(file.name)
      .data_set("transcript-excerpt", file.path)
      .data_set("excerpt-key", spec_key)
      .data_set("excerpt-owner", owner.key())
      .data_set("excerpt-state", state_attr),
    [
      @html.div(class="chat-excerpt-header", [
        @html.button(
          type_="button",
          class="chat-excerpt-title-link",
          title=open_title,
          attrs=ctx_attrs,
          on_click=open(open_target),
          meta,
        ),
        @html.button(
          type_="button",
          class="chat-excerpt-open",
          title=open_title,
          attrs=ctx_attrs.aria_label(open_title),
          on_click=open(open_target),
          @icons.icon(@icons.icon_link_external),
        ),
      ]),
      body_node,
    ],
  )
}

///|
// language = javascript
extern "js" fn catch_excerpt_promise(
  promise : @js_async.Promise[Unit],
  on_reject : () -> Unit,
) -> Unit =
  #|(promise, onReject) => { Promise.resolve(promise).catch(() => onReject()); }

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
    let key = card.get_attribute("data-excerpt-key").unwrap_or("")
    let stamp = "\{owner}\u{0000}\{key}"
    if card.get_attribute("data-excerpt-observed") == Some(stamp) {
      continue
    }
    card.set_attribute("data-excerpt-observed", stamp)
    observer.observe(card)
  }
}
