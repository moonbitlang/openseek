///|
priv enum ResolvedFindTarget {
  TranscriptTarget(scope~ : String)
  PreviewTarget(surface~ : @fileeditor.PreviewFindSurface, scope~ : String)
}

///|
/// Tracks the most recently clicked reading pane so Cmd/Ctrl+F routes naturally
/// in split view even when `#transcript` prose leaves `activeElement` on `body`.
let last_reading_pane : Ref[@page_find.Target] = Ref(@page_find.Preview)

///|
// language = javascript
extern "js" fn has_dom_document() -> Bool =
  #|() => typeof document === "object"

///|
// language = javascript
extern "js" fn blur_page_find_input() -> Unit =
  #|() => {
  #|  if (typeof document !== "object") return;
  #|  const el = document.getElementById("page-find-input");
  #|  if (el && document.activeElement === el && typeof el.blur === "function") {
  #|    el.blur();
  #|  }
  #|}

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
    last_reading_pane.val = @page_find.Preview
  } else if element.closest("main") is Some(_) {
    last_reading_pane.val = @page_find.Transcript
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
fn preferred_find_pane(state : @page_find.State) -> @page_find.Target {
  if has_dom_document() && @dom.document().get_active_element() is Some(element) {
    if state.is_open() &&
      element.get_attribute("id") == Some(@page_find.InputId) {
      return state.target()
    }
    if element.closest(".editor") is Some(_) {
      return @page_find.Preview
    }
    if element.closest("main") is Some(_) {
      return @page_find.Transcript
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
fn Model::can_trigger_find(self : Model) -> Bool {
  self.transcript_find_scope() is Some(_) ||
  self.preview_find_surface() is Some(_)
}

///|
fn Model::resolve_find_target(
  self : Model,
  prefer : @page_find.Target,
) -> ResolvedFindTarget? {
  let transcript = self.transcript_find_scope()
  let preview = self.preview_find_surface()
  match (prefer, transcript, preview) {
    (@page_find.Transcript, Some(scope), _) => Some(TranscriptTarget(scope~))
    (@page_find.Preview, _, Some((surface, scope))) =>
      Some(PreviewTarget(surface~, scope~))
    (_, Some(scope), None) => Some(TranscriptTarget(scope~))
    (_, None, Some((surface, scope))) => Some(PreviewTarget(surface~, scope~))
    (_, None, None) => None
  }
}

///|
fn Model::active_find_for_open_state(
  self : Model,
  state : @page_find.State,
) -> ResolvedFindTarget? {
  guard state.is_open() else { return None }
  match state.target() {
    @page_find.Transcript =>
      self
      .transcript_find_scope()
      .filter(scope => scope == state.scope())
      .map(scope => TranscriptTarget(scope~))
    @page_find.Preview =>
      match self.preview_find_surface() {
        Some((OfficeInput, _)) => None
        Some((surface, scope)) if scope == state.scope() =>
          Some(PreviewTarget(surface~, scope~))
        _ => None
      }
  }
}

///|
fn clear_find_side_effects_cmd() -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    @page_find.clear_dom_find()
    @fileeditor.clear_preview_model_find(restore_focus=false)
  })
}

///|
fn run_find_for_resolved(
  dispatch : @cmd.Emit[Msg],
  resolved : ResolvedFindTarget,
  state : @page_find.State,
  scroll~ : Bool,
) -> @cmd.Cmd {
  match resolved {
    TranscriptTarget(scope~) =>
      @page_find.dom_find_command(
        "transcript",
        scope,
        state.query(),
        state.index(),
        scroll~,
        dispatch.map(m => PageFind(m)),
      )
    PreviewTarget(surface=DomContainer(container_id), scope~) =>
      @page_find.dom_find_command(
        container_id,
        scope,
        state.query(),
        state.index(),
        scroll~,
        dispatch.map(m => PageFind(m)),
      )
    PreviewTarget(surface~, scope~) => {
      let query = state.query()
      let target_index = state.index()
      @cmd.custom_cmd(
        scheduler => {
          let (current, total) = @fileeditor.apply_preview_model_find(
            surface,
            query,
            target_index,
            scroll~,
          )
          scheduler.add(
            dispatch(
              PageFind(@page_find.Counted(scope~, query~, current~, total~)),
            ),
          )
        },
        kind=@cmd.after_render,
      )
    }
  }
}

///|
fn handle_find_requested(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard model.resolve_find_target(preferred_find_pane(model.page_find))
    is Some(resolved) else {
    return (@cmd.none, model)
  }
  if resolved is PreviewTarget(surface=OfficeInput, ..) {
    let cleanup = if model.page_find.is_open() {
      clear_find_side_effects_cmd()
    } else {
      @cmd.none
    }
    return (
      @cmd.batch([cleanup, @fileeditor.focus_office_find_input()]),
      { ..model, page_find: model.page_find.dismissed(), },
    )
  }
  let (target, scope, seed, uses_dom) = match resolved {
    TranscriptTarget(scope~) =>
      (
        @page_find.Transcript,
        scope,
        @page_find.selection_seed_in("transcript"),
        true,
      )
    PreviewTarget(surface~, scope~) => {
      let seed = match surface {
        DomContainer(id) => @page_find.selection_seed_in(id)
        ViewerModel | LineDiffModel | OfficeInput =>
          @fileeditor.preview_selection_seed(surface)
      }
      (@page_find.Preview, scope, seed, surface is DomContainer(_))
    }
  }
  last_reading_pane.val = target
  let next_find = model.page_find.open_for(target, scope, seed?)
  let switch_cleanup = @cmd.custom_cmd(_ => {
    if uses_dom {
      @fileeditor.clear_preview_model_find(restore_focus=false)
    } else {
      @page_find.clear_dom_find()
    }
  })
  let search_cmd = if next_find.query().is_empty() {
    clear_find_side_effects_cmd()
  } else {
    run_find_for_resolved(dispatch, resolved, next_find, scroll=true)
  }
  (
    @cmd.batch([
      switch_cleanup,
      search_cmd,
      @page_find.focus_input_after_render(select=true),
    ]),
    { ..model, page_find: next_find, },
  )
}

///|
fn handle_page_find_msg(
  dispatch : @cmd.Emit[Msg],
  msg : @page_find.Msg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  match msg {
    @page_find.Close => {
      guard model.page_find.is_open() else { return (@cmd.none, model) }
      let restore_preview = model.page_find.target() is @page_find.Preview
      let cmd = @cmd.custom_cmd(
        _ => {
          @page_find.clear_dom_find()
          @fileeditor.clear_preview_model_find(restore_focus=restore_preview)
          if !restore_preview {
            blur_page_find_input()
          }
        },
        kind=@cmd.after_render,
      )
      (cmd, { ..model, page_find: model.page_find.dismissed(), })
    }
    @page_find.Counted(scope~, query~, current~, total~) =>
      (
        @cmd.none,
        {
          ..model,
          page_find: model.page_find.counted(scope~, query~, current~, total~),
        },
      )
    @page_find.QueryChanged(query) => {
      guard model.page_find.is_open() else { return (@cmd.none, model) }
      let next_find = model.page_find.with_query(query)
      match model.active_find_for_open_state(next_find) {
        Some(resolved) =>
          (
            run_find_for_resolved(dispatch, resolved, next_find, scroll=true),
            { ..model, page_find: next_find, },
          )
        None =>
          (
            clear_find_side_effects_cmd(),
            { ..model, page_find: next_find.dismissed(), },
          )
      }
    }
    @page_find.Step(backward) => {
      guard model.page_find.is_open() && !model.page_find.query().is_empty() else {
        return (@cmd.none, model)
      }
      let next_find = model.page_find.stepped(backward~)
      match model.active_find_for_open_state(next_find) {
        Some(resolved) =>
          (
            run_find_for_resolved(dispatch, resolved, next_find, scroll=true),
            { ..model, page_find: next_find, },
          )
        None =>
          (
            clear_find_side_effects_cmd(),
            { ..model, page_find: next_find.dismissed(), },
          )
      }
    }
  }
}

///|
fn reconcile_page_find(previous : Model, model : Model) -> (@cmd.Cmd, Model) {
  let prev_preview_scope = previous.preview_find_surface().map(pair => pair.1)
  let next_preview_scope = model.preview_find_surface().map(pair => pair.1)
  if next_preview_scope is Some(_) && next_preview_scope != prev_preview_scope {
    last_reading_pane.val = @page_find.Preview
  }
  if model.page_find.is_open() &&
    model.active_find_for_open_state(model.page_find) is None {
    return (
      clear_find_side_effects_cmd(),
      { ..model, page_find: model.page_find.dismissed(), },
    )
  }
  (@cmd.none, model)
}
