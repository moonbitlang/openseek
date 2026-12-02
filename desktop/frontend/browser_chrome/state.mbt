// Placement, toolbar navigation, and element-annotation state machine for the
// desktop window's native Browser views. Root overlays and dock tab ownership
// stay in the shell; this package consumes pure values and reports root work
// through `Effect`.

///|
/// Model-driven placement inputs while a native view should be visible.
#derive(Eq, Debug)
pub(all) struct Geometry {
  desired : Int32
  sidebar_open : Bool
  narrow : Bool
  terminal_open : Bool
  right_panel_expanded : Bool
  tree_layout : String
}

///|
#derive(Eq)
priv struct AnnotationSession {
  id : Int32
  request : String
  owner : @interop.ConversationIdentity
  codex : Bool
  state : @preview.Annotation
}

///|
/// Last-commanded native view placement (`shown`, `rect`, damping `geo`) and
/// active element-annotation capture.
#derive(Eq)
struct State {
  shown : Int32?
  rect : @preview.Rect?
  geo : Geometry?
  annotation : AnnotationSession?
  annotation_generation : Int32
}

///|
pub fn State::State() -> State {
  {
    shown: None,
    rect: None,
    geo: None,
    annotation: None,
    annotation_generation: 0,
  }
}

///|
pub(all) enum Msg {
  AddressEdited(String)
  NavigateSubmitted
  Back
  Forward
  Reload
  OpenExternal
  PaneMeasured(rect~ : @preview.Rect)
  Annotation(@preview.AnnotationMsg)
  HostError(String)
}

///|
#derive(Eq)
pub(all) enum Effect {
  NotifyError(String)
  BeginEditorNavigation
  AttachAnnotation(
    owner~ : @interop.ConversationIdentity,
    codex~ : Bool,
    element~ : @protocol.BrowserElement,
  )
}

///|
pub fn State::shown(self : State) -> Int32? {
  self.shown
}

///|
pub fn State::rect(self : State) -> @preview.Rect? {
  self.rect
}

///|
pub fn State::annotation(self : State) -> @preview.Annotation {
  self.annotation.map_or(@preview.Idle, session => session.state)
}

///|
pub fn State::annotation_request(self : State) -> String? {
  self.annotation.map(session => session.request)
}

///|
pub fn State::reset_pane(self : State) -> State {
  { ..self, shown: None, rect: None, geo: None, }
}

///|
/// Drop cached bounds/geometry while keeping another shown view recorded so
/// the next measurement hides it before showing the reused tab.
pub fn State::reset_pane_for_reuse(self : State, id : Int32) -> State {
  {
    ..self,
    shown: self.shown.filter(shown => shown != id),
    rect: None,
    geo: None,
  }
}

///|
/// Close a tab's native view and retire its placement in the same transition
/// so sync does not enqueue a hide behind the close.
pub fn State::close_tab(self : State, id : Int32) -> (@cmd.Cmd, State) {
  let next = if self.shown == Some(id) { self.reset_pane() } else { self }
  (ordered_op(@commands.browser_close, { id, }), next)
}

///|
/// Reassert visibility when OS window focus returns from the native page.
pub fn State::reassert_visibility(self : State, desired? : Int32) -> @cmd.Cmd {
  if desired is Some(id) && self.shown == Some(id) {
    set_visible(id~, visible=true)
  } else {
    @cmd.none
  }
}

///|
/// Reapply theme on navigation commit/load settlement and cancel any selecting
/// annotation when its page navigates away.
pub fn State::on_preview_msg(
  self : State,
  msg : @preview.Msg,
  dark~ : Bool,
) -> (@cmd.Cmd, State) {
  let theme_cmd = match msg {
    @preview.Msg::Navigated(id~, ..)
    | @preview.Msg::LoadingChanged(id~, loading=false) => set_theme(id~, dark~)
    _ => @cmd.none
  }
  let navigating = match msg {
    @preview.Msg::Navigated(id~, ..)
    | @preview.Msg::LoadingChanged(id~, loading=true) => Some(id)
    _ => None
  }
  let (cancel_cmd, next) = if self.annotation is Some(session) &&
    session.state is Selecting &&
    navigating == Some(session.id) {
    (
      cancel_capture(id=session.id, request=session.request),
      { ..self, annotation: None, },
    )
  } else {
    (@cmd.none, self)
  }
  (@cmd.batch([theme_cmd, cancel_cmd]), next)
}

///|
/// Reconcile native view visibility/measurement with the settled `Geometry?`.
pub fn State::sync(
  self : State,
  dispatch : @cmd.Emit[Msg],
  geometry : Geometry?,
) -> (@cmd.Cmd, State) {
  match geometry {
    None =>
      if self.shown is Some(old) {
        (set_visible(id=old, visible=false), self.reset_pane())
      } else if self.geo is Some(_) {
        (@cmd.none, self.reset_pane())
      } else {
        (@cmd.none, self)
      }
    Some(geo) =>
      if self.geo == Some(geo) {
        (@cmd.none, self)
      } else {
        (
          @cmd.batch([watch_pane(dispatch), measure_pane(dispatch)]),
          { ..self, geo: Some(geo), },
        )
      }
  }
}

///|
pub fn State::reconcile_annotation(
  self : State,
  owner~ : @interop.ConversationIdentity,
  codex~ : Bool,
  desired? : Int32,
) -> (@cmd.Cmd, State) {
  guard self.annotation is Some(session) else { return (@cmd.none, self) }
  if owner == session.owner &&
    codex == session.codex &&
    desired == Some(session.id) {
    return (@cmd.none, self)
  }
  (
    cancel_capture(id=session.id, request=session.request),
    { ..self, annotation: None, },
  )
}

///|
fn State::update_annotation(
  self : State,
  dispatch : @cmd.Emit[Msg],
  msg : @preview.AnnotationMsg,
  preview : @preview.State,
  active_browser : Int32?,
  desired : Int32?,
  is_desktop : Bool,
  owner : @interop.ConversationIdentity?,
  codex : Bool,
  can_compose : Bool,
) -> (@cmd.Cmd, State, Effect?) {
  match msg {
    Start => {
      guard is_desktop &&
        active_browser is Some(id) &&
        @preview.page(preview, id) is Some(page) &&
        page.url is Some(_) else {
        return (@cmd.none, self, None)
      }
      guard owner is Some(owner) && can_compose else {
        return (
          @cmd.none,
          self,
          Some(NotifyError("Open a chat before adding a browser annotation.")),
        )
      }
      let generation = self.annotation_generation + 1
      let request = generation.to_string()
      let cancel = self.annotation.map_or(@cmd.none, old => {
        cancel_capture(id=old.id, request=old.request)
      })
      (
        @cmd.batch([cancel, capture_element(dispatch, { id, request, })]),
        {
          ..self,
          annotation: Some({ id, request, owner, codex, state: Selecting, }),
          annotation_generation: generation,
        },
        None,
      )
    }
    Cancel => {
      let cmd = self.annotation.map_or(@cmd.none, s => {
        cancel_capture(id=s.id, request=s.request)
      })
      (cmd, { ..self, annotation: None, }, None)
    }
    Picked(request~, result) => {
      guard self.annotation is Some(session) &&
        session.request == request &&
        session.state is Selecting else {
        return (@cmd.none, self, None)
      }
      guard owner == Some(session.owner) &&
        codex == session.codex &&
        desired == Some(session.id) else {
        return (@cmd.none, { ..self, annotation: None, }, None)
      }
      match result {
        Ok(Selected(element)) =>
          (
            @cmd.none,
            { ..self, annotation: None, },
            Some(
              AttachAnnotation(
                owner=session.owner,
                codex=session.codex,
                element~,
              ),
            ),
          )
        Ok(Cancelled) => (@cmd.none, { ..self, annotation: None, }, None)
        Err(error) =>
          (
            @cmd.none,
            { ..self, annotation: Some({ ..session, state: Failed(error), }), },
            None,
          )
      }
    }
  }
}

///|
pub fn State::update(
  self : State,
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  preview~ : @preview.State,
  active_browser? : Int32,
  desired? : Int32,
  is_desktop~ : Bool = false,
  dark~ : Bool = false,
  owner? : @interop.ConversationIdentity,
  codex~ : Bool = false,
  can_compose~ : Bool = false,
) -> (@cmd.Cmd, State, @preview.State, Effect?) {
  let on_error = dispatch.map(message => HostError(message))
  match msg {
    AddressEdited(value) =>
      if active_browser is Some(id) {
        (
          @cmd.none,
          self,
          @preview.update(@preview.Msg::InputChanged(id~, value~), preview),
          None,
        )
      } else {
        (@cmd.none, self, preview, None)
      }
    NavigateSubmitted => {
      guard active_browser is Some(id) &&
        @preview.page(preview, id) is Some(page) &&
        @preview.normalize_url(page.input) is Some(url) else {
        return (@cmd.none, self, preview, None)
      }
      let host_owner = owner.bind(o => o.host())
      // Re-navigating an existing tab resets placement because `browser.navigate`
      // may rebuild a hidden view; a blank tab has no placement to reset yet.
      let (cmd, next) = if page.url is Some(_) {
        (
          navigate_view(on_error~, id~, url~, dark~, owner=host_owner),
          self.reset_pane(),
        )
      } else {
        (open_view(on_error~, id~, url~, dark~, owner=host_owner), self)
      }
      (
        cmd,
        next,
        @preview.navigate(preview, id, url),
        Some(BeginEditorNavigation),
      )
    }
    Back | Forward | Reload => {
      guard active_browser is Some(id) &&
        @preview.page(preview, id) is Some(page) &&
        page.url is Some(_) else {
        return (@cmd.none, self, preview, None)
      }
      let command = match msg {
        Back => @commands.browser_back
        Forward => @commands.browser_forward
        _ => @commands.browser_reload
      }
      (ordered_op(command, { id, }, on_error~), self, preview, None)
    }
    OpenExternal => {
      guard active_browser is Some(id) &&
        @preview.page(preview, id) is Some(page) &&
        page.url is Some(url) else {
        return (@cmd.none, self, preview, None)
      }
      (open_external_link(on_error~, url), self, preview, None)
    }
    PaneMeasured(rect~) => {
      guard desired is Some(id) && rect.width > 0 && rect.height > 0 else {
        return (@cmd.none, self, preview, None)
      }
      let cmds : Array[@cmd.Cmd] = []
      if self.rect != Some(rect) || self.shown != Some(id) {
        cmds.push(
          ordered_op(@commands.browser_set_bounds, {
            id,
            x: rect.x,
            y: rect.y,
            width: rect.width,
            height: rect.height,
          }),
        )
      }
      if self.shown != Some(id) {
        // Bounds land before visibility so the view never flashes elsewhere.
        if self.shown is Some(old) {
          cmds.push(set_visible(id=old, visible=false))
        }
        cmds.push(set_visible(id~, visible=true))
      }
      (
        @cmd.batch(cmds),
        { ..self, shown: Some(id), rect: Some(rect), },
        preview,
        None,
      )
    }
    Annotation(msg) => {
      let (cmd, next, effect) = self.update_annotation(
        dispatch, msg, preview, active_browser, desired, is_desktop, owner, codex,
        can_compose,
      )
      (cmd, next, preview, effect)
    }
    HostError(message) => (@cmd.none, self, preview, Some(NotifyError(message)))
  }
}
