///|
const PageFindInputId : String = "page-find-input"

///|
#derive(Eq, Debug)
enum PageFindPane {
  TranscriptPane
  PreviewPane
}

///|
fn PageFindPane::wire(self : PageFindPane) -> String {
  match self {
    TranscriptPane => "transcript"
    PreviewPane => "preview"
  }
}

///|
#derive(Eq, Debug)
enum PageFindBackend {
  EditorCode
  EditorLineDiff
  ProtonPage
}

///|
#derive(Eq, Debug)
struct PageFindSession {
  generation : Int32
  pane : PageFindPane
  backend : PageFindBackend
  scope : String
  document_name : String?
  revision : String
  seed : String?
}

///|
priv enum FindAction {
  FocusOfficeToolbar
  OpenWidget(
    pane~ : PageFindPane,
    backend~ : PageFindBackend,
    scope~ : String,
    document_name~ : String?,
    revision~ : String,
  )
  BrowserPassthrough
}

///|
/// Remembers the most recently clicked reading pane (`#transcript` vs `.editor`).
/// Typing in `.composer` deliberately does not overwrite an open preview pane.
let last_reading_pane : Ref[PageFindPane] = Ref(PreviewPane)

///|
fn record_reading_pane_pointer_target(raw : @dom.EventTarget) -> Unit {
  let element = match raw.to_element() {
    Some(element) => Some(element)
    None => raw.to_node().bind(node => node.get_parent_element())
  }
  guard element is Some(element) && element.closest(".page-find-bar") is None else {
    return
  }
  if element.closest(".editor") is Some(_) {
    last_reading_pane.val = PreviewPane
  } else if element.closest("#transcript") is Some(_) {
    last_reading_pane.val = TranscriptPane
  }
}

///|
fn find_shortcut_blocked_by_focus() -> Bool {
  guard has_dom_document() else { return false }
  if @dom.document().query_selector("dialog[open]").to_option() is Some(_) {
    return true
  }
  guard @dom.document().get_active_element() is Some(element) else {
    return false
  }
  element.closest(
    ".terminal-panel, dialog, [role=menu], [role=dialog], [role=alertdialog], [role=listbox], .dock-menu, [aria-haspopup][aria-expanded=true]",
  )
  is Some(_)
}

///|
fn preferred_find_pane(session : PageFindSession?) -> PageFindPane {
  if has_dom_document() && @dom.document().get_active_element() is Some(element) {
    if session is Some(active) &&
      element.get_attribute("id") == Some(PageFindInputId) {
      return active.pane
    }
    if element.closest(".editor") is Some(_) {
      return PreviewPane
    }
    if element.closest("#transcript") is Some(_) {
      return TranscriptPane
    }
  }
  last_reading_pane.val
}

///|
fn Model::transcript_find_scope(self : Model) -> String? {
  let column = self.chat_column()
  guard self.screen is Chat &&
    !covering_overlay(self) &&
    self.page_notice(column) is None &&
    !(self.terminal_panel_visible() && self.terminal_panel.maximized) &&
    !(self.file_panel_visible() && (self.right_panel_expanded || self.narrow)) &&
    self.transcript_slot() is Some(slot) else {
    return None
  }
  Some("transcript:" + slot.key())
}

///|
fn Model::preview_find_surface(
  self : Model,
) -> (@fileeditor.PreviewFindSurface, String)? {
  let column = self.chat_column()
  guard self.screen is Chat &&
    !covering_overlay(self) &&
    !@mobile_shell.owns(WorkspacePanel) &&
    self.page_notice(column) is None &&
    !(self.terminal_panel_visible() && self.terminal_panel.maximized) &&
    self.file_panel_visible() else {
    return None
  }
  @fileeditor.active_find_surface(self.file_panel, file_ctx(self))
}

///|
fn Model::resolve_find_action(
  self : Model,
  prefer : PageFindPane,
) -> FindAction? {
  let transcript = self.transcript_find_scope()
  let preview = self.preview_find_surface()
  let chosen_preview = match (prefer, transcript, preview) {
    (TranscriptPane, Some(scope), _) =>
      return Some(
        if self.is_desktop {
          OpenWidget(
            pane=TranscriptPane,
            backend=ProtonPage,
            scope~,
            document_name=None,
            revision="",
          )
        } else {
          BrowserPassthrough
        },
      )
    (PreviewPane, _, Some(pair)) => Some(pair)
    (_, Some(scope), None) =>
      return Some(
        if self.is_desktop {
          OpenWidget(
            pane=TranscriptPane,
            backend=ProtonPage,
            scope~,
            document_name=None,
            revision="",
          )
        } else {
          BrowserPassthrough
        },
      )
    (_, None, Some(pair)) => Some(pair)
    (_, None, None) => None
  }
  guard chosen_preview is Some((surface, scope)) else { return None }
  match surface {
    OfficeToolbar => Some(FocusOfficeToolbar)
    CodeViewer(label~, revision~) =>
      Some(
        OpenWidget(
          pane=PreviewPane,
          backend=EditorCode,
          scope~,
          document_name=Some(label),
          revision~,
        ),
      )
    LineDiffViewer(label~, revision~) =>
      Some(
        OpenWidget(
          pane=PreviewPane,
          backend=EditorLineDiff,
          scope~,
          document_name=Some(label),
          revision~,
        ),
      )
    PageDom(label~) =>
      Some(
        if self.is_desktop {
          OpenWidget(
            pane=PreviewPane,
            backend=ProtonPage,
            scope~,
            document_name=Some(label),
            revision="",
          )
        } else {
          BrowserPassthrough
        },
      )
  }
}

///|
/// Evaluate a Cmd/Ctrl+F chord at keydown time. On Web, DOM surfaces return
/// `(false, ...)` so the browser's own native Find bar opens unimpeded while
/// still dismissing any earlier virtualized-editor Find bar.
fn Model::shortcut_find_decision(
  self : Model,
  emit : @cmd.Emit[Msg],
) -> (Bool, @cmd.Cmd?) {
  let prefer = preferred_find_pane(self.page_find)
  match self.resolve_find_action(prefer) {
    None => (false, None)
    Some(BrowserPassthrough) =>
      if self.page_find is Some(_) {
        (false, Some(emit(ClosePageFind)))
      } else {
        (false, None)
      }
    Some(FocusOfficeToolbar | OpenWidget(..)) =>
      (true, Some(emit(FindRequested)))
  }
}

///|
/// Clean `#page-find-input` caret/selection captured before Blink's native
/// `find_in_page` mutates the frame selection.
let last_find_input_selection : Ref[@js.Value?] = Ref(None)

///|
fn stop_proton_find_cmd(
  clear_selection~ : Bool = true,
  preserve_input_focus~ : Bool = false,
  keep_captured_selection~ : Bool = false,
) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    let snap = if preserve_input_focus {
      if keep_captured_selection && last_find_input_selection.val is Some(prev) {
        Some(prev)
      } else {
        let fresh = capture_input_selection_by_id(PageFindInputId)
        last_find_input_selection.val = Some(fresh)
        Some(fresh)
      }
    } else {
      last_find_input_selection.val = None
      None
    }
    if @interop.openseek_api() is Some(_) {
      @js.Promise::from_async(() => {
        let _ = @interop.bridge_request(
          @interop.ChannelId::Local,
          @commands.app_stop_find_in_page,
          { clear_selection, },
        ) catch {
          _ => return
        }
        if snap is Some(snap) {
          restore_input_selection_by_id(PageFindInputId, snap)
        }
      })
      |> ignore
    }
  })
}

///|
fn cleanup_backend_cmd(
  backend : PageFindBackend,
  restore_focus~ : Bool,
) -> @cmd.Cmd {
  match backend {
    ProtonPage =>
      @cmd.batch([
        stop_proton_find_cmd(clear_selection=true),
        @cmd.custom_cmd(
          _ => if restore_focus { blur_active_element_by_id(PageFindInputId) },
          kind=@cmd.after_render,
        ),
      ])
    EditorCode | EditorLineDiff =>
      @cmd.custom_cmd(
        _ => @fileeditor.clear_preview_model_find(restore_focus~),
        kind=@cmd.after_render,
      )
  }
}

///|
fn selection_seed_for_action(
  pane : PageFindPane,
  backend : PageFindBackend,
) -> String? {
  match backend {
    EditorCode =>
      @fileeditor.preview_selection_seed(CodeViewer(label="", revision=""))
    EditorLineDiff =>
      @fileeditor.preview_selection_seed(LineDiffViewer(label="", revision=""))
    ProtonPage => {
      let id = match pane {
        TranscriptPane => "transcript"
        PreviewPane => "markdown-viewer-host"
      }
      let raw = dom_selection_seed_in(id)
      if raw.is_empty() {
        let fallback = dom_selection_seed_in("semantic-review-host")
        if fallback.is_empty() {
          None
        } else {
          Some(fallback)
        }
      } else {
        Some(raw)
      }
    }
  }
}

///|
fn handle_find_requested(model : Model) -> (@cmd.Cmd, Model) {
  let prefer = preferred_find_pane(model.page_find)
  guard model.resolve_find_action(prefer) is Some(action) else {
    return (@cmd.none, model)
  }
  match action {
    BrowserPassthrough =>
      if model.page_find is Some(prev) {
        (
          cleanup_backend_cmd(prev.backend, restore_focus=false),
          { ..model, page_find: None, },
        )
      } else {
        (@cmd.none, model)
      }
    FocusOfficeToolbar => {
      let cleanup = match model.page_find {
        Some(prev) => cleanup_backend_cmd(prev.backend, restore_focus=false)
        None => @cmd.none
      }
      (
        @cmd.batch([cleanup, @fileeditor.focus_office_find_input()]),
        { ..model, page_find: None, },
      )
    }
    OpenWidget(pane~, backend~, scope~, document_name~, revision~) => {
      last_reading_pane.val = pane
      let switch_cleanup = match model.page_find {
        Some(prev) if prev.backend != backend =>
          cleanup_backend_cmd(prev.backend, restore_focus=false)
        _ => @cmd.none
      }
      let next_seq = model.page_find_seq + 1
      let seed = selection_seed_for_action(pane, backend)
      let session : PageFindSession = {
        generation: next_seq,
        pane,
        backend,
        scope,
        document_name,
        revision,
        seed,
      }
      (
        @cmd.batch([switch_cleanup, focus_page_find_input_cmd()]),
        { ..model, page_find: Some(session), page_find_seq: next_seq, },
      )
    }
  }
}

///|
fn handle_close_page_find(model : Model) -> (@cmd.Cmd, Model) {
  guard model.page_find is Some(prev) else { return (@cmd.none, model) }
  (
    cleanup_backend_cmd(prev.backend, restore_focus=true),
    { ..model, page_find: None, },
  )
}

///|
fn reconcile_page_find(previous : Model, model : Model) -> (@cmd.Cmd, Model) {
  let prev_preview_scope = previous.preview_find_surface().map(pair => pair.1)
  let next_preview_scope = model.preview_find_surface().map(pair => pair.1)
  if next_preview_scope is Some(_) && next_preview_scope != prev_preview_scope {
    last_reading_pane.val = PreviewPane
  }
  guard model.page_find is Some(active) else { return (@cmd.none, model) }
  let refreshed : PageFindSession? = match active.pane {
    TranscriptPane =>
      if model.is_desktop && model.transcript_find_scope() == Some(active.scope) {
        Some(active)
      } else {
        None
      }
    PreviewPane =>
      match model.preview_find_surface() {
        Some((CodeViewer(label~, revision~), scope)) if active.backend
          is EditorCode &&
          scope == active.scope =>
          Some({ ..active, document_name: Some(label), revision, })
        Some((LineDiffViewer(label~, revision~), scope)) if active.backend
          is EditorLineDiff &&
          scope == active.scope =>
          Some({ ..active, document_name: Some(label), revision, })
        Some((PageDom(label~), scope)) if model.is_desktop &&
          active.backend is ProtonPage &&
          scope == active.scope =>
          Some({ ..active, document_name: Some(label), })
        _ => None
      }
  }
  match refreshed {
    Some(updated) =>
      if updated == active {
        (@cmd.none, model)
      } else {
        (@cmd.none, { ..model, page_find: Some(updated), })
      }
    None =>
      (
        cleanup_backend_cmd(active.backend, restore_focus=false),
        { ..model, page_find: None, },
      )
  }
}

///|
/// Pure helper computing displayed `(current, total)` and action from a raw
/// Proton `FoundInPage` report, accounting for `#page-find-input`'s single
/// trailing self-match at the end of `#app`.
priv enum ProtonMatchResolution {
  ClearSelfOnly
  SkipTrailingSelf
  Settled(current~ : Int32, total~ : Int32)
}

///|
fn resolve_proton_find_result(
  payload : @protocol.AppFoundInPagePayload,
  already_skipped~ : Bool,
) -> ProtonMatchResolution {
  if payload.matches <= 1 {
    if payload.final_update {
      ClearSelfOnly
    } else {
      Settled(current=0, total=0)
    }
  } else {
    let real_total = payload.matches - 1
    if payload.active_match_ordinal >= payload.matches {
      if payload.final_update && !already_skipped {
        SkipTrailingSelf
      } else {
        Settled(current=1, total=real_total)
      }
    } else {
      let current = payload.active_match_ordinal.clamp(min=1, max=real_total)
      Settled(current~, total=real_total)
    }
  }
}

///|
#derive(Eq)
priv struct PageFindWidgetState {
  applied_active : Bool
  applied_generation : Int32
  applied_scope : String
  applied_backend : PageFindBackend?
  applied_revision : String
  query : String
  composing : Bool
  current : Int32
  total : Int32
  last_forward : Bool
  skipped_self_match : Bool
  proton_request_id : Int32
}

///|
priv enum PageFindWidgetMsg {
  SyncSession(PageFindSession?)
  QueryChanged(String)
  CompositionStarted
  CompositionEnded(String)
  Step(Bool)
  EditorCounted(
    scope~ : String,
    query~ : String,
    current~ : Int32,
    total~ : Int32,
  )
  ProtonRequestStarted(query~ : String, request_id~ : Int32)
  ProtonFound(@protocol.AppFoundInPagePayload)
}

///|
priv suberror ProtonFoundSub {
  ProtonFoundSub(@cmd.Emit[PageFindWidgetMsg])
}

///|
/// `create_state_with_input` does not refresh `subscriptions` when `input`
/// changes. Key a reactive child state by `(generation, scope, revision)` so
/// every open, re-open (`Cmd/Ctrl+F`), target switch, disk reload, or close
/// dispatches `SyncSession` deterministically.
fn page_find_session_signal(
  session_val : @rabbita.Val[PageFindSession?],
  emit : @cmd.Emit[PageFindWidgetMsg],
) -> @rabbita.Val[Unit] {
  session_val.switch_by(
    by=session => {
      match session {
        None => "closed"
        Some(s) => "\{s.generation}:\{s.scope}:\{s.revision}"
      }
    },
    session => {
      let (signal, _) = @rabbita.create_state_with_init(
        init=_ => ((), emit(SyncSession(session))),
        update=(_, _ : Unit, _) => ((), @cmd.none),
      )
      signal
    },
  )
}

///|
fn proton_found_subscription(emit : @cmd.Emit[PageFindWidgetMsg]) -> @sub.Sub {
  @sub.custom_sub("page-find-proton-events", Local, ProtonFoundSub(emit), (
    payload,
    scheduler,
  ) => {
    guard payload is ProtonFoundSub(initial_emit) else { return None }
    guard @interop.moonbit_bridge_root() is Some(bridge) &&
      @interop.js_prop(bridge, "events") is Some(events) &&
      @interop.js_prop(events, "on") is Some(_) else {
      return None
    }
    let mut emit = initial_emit
    let unsubscribe = subscribe_found_in_page(bridge, event => {
      guard @interop.js_prop(event, "payload") is Some(raw) else { return }
      let json = raw.to_json() catch { _ => return }
      let decoded : @protocol.AppFoundInPagePayload = @json.from_json(json) catch {
        _ => return
      }
      scheduler.add(emit(ProtonFound(decoded)))
    })
    Some({
      unload: _ => unsubscribe(),
      update_tagger: next_payload => {
        if next_payload is ProtonFoundSub(next_emit) {
          emit = next_emit
        }
      },
    })
  })
}

///|
fn run_backend_find_cmd(
  session : PageFindSession,
  query : String,
  forward~ : Bool,
  step~ : Bool,
  new_session~ : Bool = false,
  keep_captured_selection~ : Bool = false,
  scroll~ : Bool,
  emit : @cmd.Emit[PageFindWidgetMsg],
) -> @cmd.Cmd {
  if query.is_empty() {
    return match session.backend {
      ProtonPage =>
        stop_proton_find_cmd(clear_selection=true, preserve_input_focus=true)
      EditorCode | EditorLineDiff =>
        @cmd.custom_cmd(
          _ => @fileeditor.clear_preview_model_find(restore_focus=false),
          kind=@cmd.after_render,
        )
    }
  }
  match session.backend {
    EditorCode | EditorLineDiff => {
      let code_viewer = session.backend is EditorCode
      let scope = session.scope
      @cmd.custom_cmd(
        scheduler => {
          let (current, total) = if step {
            @fileeditor.preview_model_find_next(code_viewer~, backward=!forward)
          } else {
            @fileeditor.preview_model_find(code_viewer~, query, scroll~)
          }
          scheduler.add(emit(EditorCounted(scope~, query~, current~, total~)))
        },
        kind=@cmd.after_render,
      )
    }
    ProtonPage =>
      @cmd.custom_cmd(
        scheduler => {
          guard @interop.openseek_api() is Some(_) else { return }
          if !keep_captured_selection || last_find_input_selection.val is None {
            last_find_input_selection.val = Some(
              capture_input_selection_by_id(PageFindInputId),
            )
          }
          // Proton follows Electron's `findNext` convention: `find_next = true`
          // resets and starts a new session (`stop_finding` + `find`), whereas
          // `find_next = false` refines or advances the current session.
          let find_next = new_session && !step
          @js.Promise::from_async(() => {
            let reply = @interop.bridge_request(
              @interop.ChannelId::Local,
              @commands.app_find_in_page,
              { query, forward, find_next, },
            ) catch {
              _ => return
            }
            scheduler.add(
              emit(ProtonRequestStarted(query~, request_id=reply.request_id)),
            )
          })
          |> ignore
        },
        kind=@cmd.after_render,
      )
  }
}

///|
fn restore_page_find_input_selection_cmd() -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if last_find_input_selection.val is Some(snap) {
        restore_input_selection_by_id(PageFindInputId, snap)
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn focus_page_find_input_cmd() -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => focus_element_by_id(PageFindInputId, true),
    kind=@cmd.after_render,
  )
}

///|
fn page_find_placeholder(
  locale : @i18n.Locale,
  document_name : String?,
) -> String {
  match (locale, document_name) {
    (SimplifiedChinese, Some(name)) => "在 \{name} 中查找"
    (TraditionalChinese, Some(name)) => "在 \{name} 中尋找"
    (Japanese, Some(name)) => "\{name} 内を検索"
    (Spanish, Some(name)) => "Buscar en \{name}"
    (English, Some(name)) => "Find in \{name}"
    (SimplifiedChinese, None) => "在对话中查找"
    (TraditionalChinese, None) => "在對話中尋找"
    (Japanese, None) => "チャット内を検索"
    (Spanish, None) => "Buscar en el chat"
    (English, None) => "Find in chat"
  }
}

///|
fn page_find_button_label(locale : @i18n.Locale, action : Int32) -> String {
  // 0 = previous, 1 = next, 2 = close
  match (locale, action) {
    (SimplifiedChinese, 0) => "上一个匹配项"
    (TraditionalChinese, 0) => "上一個符合項目"
    (Japanese, 0) => "前の一致"
    (Spanish, 0) => "Coincidencia anterior"
    (_, 0) => "Previous match"
    (SimplifiedChinese, 1) => "下一个匹配项"
    (TraditionalChinese, 1) => "下一個符合項目"
    (Japanese, 1) => "次の一致"
    (Spanish, 1) => "Coincidencia siguiente"
    (_, 1) => "Next match"
    (SimplifiedChinese, _) => "关闭查找"
    (TraditionalChinese, _) => "關閉尋找"
    (Japanese, _) => "検索を閉じる"
    (Spanish, _) => "Cerrar búsqueda"
    (_, _) => "Close find"
  }
}

///|
/// Self-contained Find bar component. Keystrokes, match stepping, and Proton
/// `FoundInPage` progress stay strictly inside component-local state so typing
/// never enters the root `Model` or re-projects Cloud conversation histories.
fn page_find_component(
  session_val : @rabbita.Val[PageFindSession?],
  locale_val : @rabbita.Val[@i18n.Locale],
  on_close : @cmd.Cmd,
) -> @rabbita.Val[@html.Html] {
  let input = session_val.map2(locale_val, (session, locale) => {
    (session, locale)
  })
  let (state, emit) = @rabbita.create_state_with_input(
    input~,
    init=(_, _) => {
      (
        PageFindWidgetState::{
          applied_active: false,
          applied_generation: 0,
          applied_scope: "",
          applied_backend: None,
          applied_revision: "",
          query: "",
          composing: false,
          current: 0,
          total: 0,
          last_forward: true,
          skipped_self_match: false,
          proton_request_id: 0,
        },
        @cmd.none,
      )
    },
    update=(state, pair, msg, emit) => {
      let (active_session, _) = pair
      match msg {
        SyncSession(None) =>
          (
            {
              ..state,
              applied_active: false,
              applied_scope: "",
              applied_backend: None,
              applied_revision: "",
              composing: false,
              current: 0,
              total: 0,
              skipped_self_match: false,
              proton_request_id: 0,
            },
            @cmd.none,
          )
        SyncSession(Some(session)) =>
          if session.generation != state.applied_generation {
            let valid_seed = match session.seed {
              Some(seed) if !seed.is_empty() &&
                seed.length() <= 200 &&
                !seed.contains("\n") &&
                !seed.contains("\r") => Some(seed)
              _ => None
            }
            let query = valid_seed.unwrap_or(state.query)
            let same_live_search = state.applied_active &&
              state.applied_scope == session.scope &&
              state.applied_backend == Some(session.backend) &&
              query == state.query &&
              !state.composing
            if same_live_search {
              (
                {
                  ..state,
                  applied_generation: session.generation,
                  applied_revision: session.revision,
                },
                focus_page_find_input_cmd(),
              )
            } else {
              let next : PageFindWidgetState = {
                applied_active: true,
                applied_generation: session.generation,
                applied_scope: session.scope,
                applied_backend: Some(session.backend),
                applied_revision: session.revision,
                query,
                composing: false,
                current: 0,
                total: 0,
                last_forward: true,
                skipped_self_match: false,
                proton_request_id: 0,
              }
              (
                next,
                @cmd.batch([
                  focus_page_find_input_cmd(),
                  run_backend_find_cmd(
                    session,
                    query,
                    forward=true,
                    step=false,
                    new_session=true,
                    scroll=true,
                    emit,
                  ),
                ]),
              )
            }
          } else if session.revision != state.applied_revision {
            let next = { ..state, applied_revision: session.revision, }
            let cmd = if state.query.is_empty() ||
              state.composing ||
              session.backend is ProtonPage {
              @cmd.none
            } else {
              run_backend_find_cmd(
                session,
                state.query,
                forward=true,
                step=false,
                scroll=false,
                emit,
              )
            }
            (next, cmd)
          } else {
            (state, @cmd.none)
          }
        CompositionStarted => ({ ..state, composing: true, }, @cmd.none)
        CompositionEnded(committed) => {
          let query = committed
          guard active_session is Some(session) else {
            return ({ ..state, query, composing: false, }, @cmd.none)
          }
          let next = {
            ..state,
            query,
            composing: false,
            current: if query.is_empty() {
              0
            } else {
              state.current
            },
            total: if query.is_empty() {
              0
            } else {
              state.total
            },
            last_forward: true,
            skipped_self_match: false,
            proton_request_id: if query.is_empty() {
              0
            } else {
              state.proton_request_id
            },
          }
          (
            next,
            run_backend_find_cmd(
              session,
              query,
              forward=true,
              step=false,
              scroll=true,
              emit,
            ),
          )
        }
        QueryChanged(query) => {
          guard active_session is Some(session) else {
            return ({ ..state, query, }, @cmd.none)
          }
          if state.composing {
            return ({ ..state, query, }, @cmd.none)
          }
          let next = {
            ..state,
            query,
            current: if query.is_empty() {
              0
            } else {
              state.current
            },
            total: if query.is_empty() {
              0
            } else {
              state.total
            },
            last_forward: true,
            skipped_self_match: false,
            proton_request_id: if query.is_empty() {
              0
            } else {
              state.proton_request_id
            },
          }
          (
            next,
            run_backend_find_cmd(
              session,
              query,
              forward=true,
              step=false,
              scroll=true,
              emit,
            ),
          )
        }
        Step(backward) => {
          guard active_session is Some(session) &&
            !state.composing &&
            !state.query.is_empty() &&
            state.total > 0 else {
            return (state, @cmd.none)
          }
          let forward = !backward
          let next = {
            ..state,
            last_forward: forward,
            skipped_self_match: false,
          }
          (
            next,
            run_backend_find_cmd(
              session,
              state.query,
              forward~,
              step=true,
              scroll=true,
              emit,
            ),
          )
        }
        EditorCounted(scope~, query~, current~, total~) => {
          guard active_session is Some(session) &&
            session.scope == scope &&
            state.query == query else {
            return (state, @cmd.none)
          }
          ({ ..state, current, total, }, @cmd.none)
        }
        ProtonRequestStarted(query~, request_id~) => {
          guard state.query == query && request_id > state.proton_request_id else {
            return (state, @cmd.none)
          }
          ({ ..state, proton_request_id: request_id, }, @cmd.none)
        }
        ProtonFound(payload) => {
          guard active_session is Some({ backend: ProtonPage, .. } as session) &&
            !state.query.is_empty() &&
            payload.request_id >= state.proton_request_id else {
            return (state, @cmd.none)
          }
          let tracked = { ..state, proton_request_id: payload.request_id, }
          match
            resolve_proton_find_result(
              payload,
              already_skipped=tracked.skipped_self_match,
            ) {
            ClearSelfOnly =>
              (
                { ..tracked, current: 0, total: 0, },
                stop_proton_find_cmd(
                  clear_selection=true,
                  preserve_input_focus=!tracked.composing,
                  keep_captured_selection=true,
                ),
              )
            SkipTrailingSelf =>
              (
                { ..tracked, skipped_self_match: true, },
                run_backend_find_cmd(
                  session,
                  tracked.query,
                  forward=tracked.last_forward,
                  step=true,
                  keep_captured_selection=true,
                  scroll=true,
                  emit,
                ),
              )
            Settled(current~, total~) =>
              (
                { ..tracked, current, total, },
                if !tracked.composing {
                  restore_page_find_input_selection_cmd()
                } else {
                  @cmd.none
                },
              )
          }
        }
      }
    },
    subscriptions=(_, _, emit) => proton_found_subscription(emit),
  )
  let sync_signal = page_find_session_signal(session_val, emit)
  state.view3(input, sync_signal, (state, pair, _) => {
    let (active_session, locale) = pair
    guard active_session is Some(session) else { return @html.nothing }
    let no_matches = state.total <= 0
    let placeholder = page_find_placeholder(locale, session.document_name)
    @html.div(
      class=if !state.query.is_empty() && !state.composing && no_matches {
        "page-find-bar no-matches"
      } else {
        "page-find-bar"
      },
      attrs=@html.Attrs::build()
        .role("search")
        .aria_label(placeholder)
        .data_set("find-target", session.pane.wire()),
      [
        @icons.icon(@icons.icon_search),
        @html.input(
          class="page-find-input",
          input_type=@html.InputType::Text,
          value=state.query,
          placeholder~,
          on_input=emit.map(value => QueryChanged(value)),
          attrs=@html.Attrs::build()
            .id(PageFindInputId)
            .autofocus(true)
            .aria_label(placeholder)
            .on_compositionstart(_ => emit(CompositionStarted))
            .on_compositionend(_ => {
              emit(CompositionEnded(input_value_by_id(PageFindInputId)))
            })
            .on_keydown((event : @dom.KeyboardEvent) => {
              if event.is_composing() || has_page_find_ime_key_code(event) {
                @cmd.none
              } else if event.key() == "Enter" {
                event.prevent_default()
                event.stop_propagation()
                emit(Step(event.shift_key()))
              } else if event.key() == "Escape" {
                event.prevent_default()
                event.stop_propagation()
                on_close
              } else {
                @cmd.none
              }
            }),
        ),
        if state.query.is_empty() || state.composing {
          @html.nothing
        } else {
          // Render count via CSS `attr(data-count)` pseudo-element so Blink's
          // native `find_in_page` never matches digits inside the counter.
          @html.span(
            class="page-find-count",
            attrs=@html.Attrs::build()
              .aria_live("polite")
              .aria_label("\{state.current} / \{state.total}")
              .data_set("count", "\{state.current} / \{state.total}"),
            @html.nothing,
          )
        },
        @ui.icon_button(
          page_find_button_label(locale, 0),
          @icons.icon(@icons.icon_arrow_up),
          compact=true,
          disabled=no_matches,
          on_click=emit(Step(true)),
        ),
        @ui.icon_button(
          page_find_button_label(locale, 1),
          @icons.icon(@icons.icon_arrow_down),
          compact=true,
          disabled=no_matches,
          on_click=emit(Step(false)),
        ),
        @ui.icon_button(
          page_find_button_label(locale, 2),
          @icons.icon(@icons.icon_close),
          compact=true,
          on_click=on_close,
        ),
      ],
    )
  })
}
