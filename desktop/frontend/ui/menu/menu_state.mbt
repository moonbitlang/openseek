///|
#derive(Eq)
priv struct Session[T] {
  target : T
  anchor : Anchor
  // Only a toggle button handles its own click after pointerdown.
  toggle_id : String?
  placement : Placement
  rev : Int32
}

///|
#derive(Eq)
priv struct Model[T] {
  session : Session[T]?
  next_rev : Int32
}

///|
priv enum Msg[T] {
  Open(
    target~ : T,
    anchor~ : Anchor,
    toggle_id~ : String?,
    placement~ : Placement,
    focus_last~ : Bool,
  )
  ToggleElement(target~ : T, element_id~ : String, placement~ : Placement)
  Close(restore_focus~ : Bool)
  Reposition
}

///|
fn[T] initial_model() -> Model[T] {
  { session: None, next_rev: 0, }
}

///|
fn notify_open_change(
  on_open_change : ((Bool) -> @cmd.Cmd)?,
  open : Bool,
) -> @cmd.Cmd {
  match on_open_change {
    Some(f) => f(open)
    None => @cmd.none
  }
}

///|
fn[T] update_model(
  content_id~ : String,
  focus_target~ : Ref[@dom.HTMLElement?],
  on_open_change~ : ((Bool) -> @cmd.Cmd)?,
  model : Model[T],
  msg : Msg[T],
) -> (Model[T], @cmd.Cmd) {
  match msg {
    Open(target~, anchor~, toggle_id~, placement~, focus_last~) => {
      let was_open = model.session is Some(_)
      let rev = model.next_rev + 1
      let next_session : Session[T] = {
        target,
        anchor,
        toggle_id,
        placement,
        rev,
      }
      let next_model : Model[T] = {
        session: Some(next_session),
        next_rev: rev,
      }
      let initial_focus : InitialFocus = if focus_last {
        LastItem
      } else {
        FirstItem
      }
      let cmd = @cmd.batch([
        capture_return_focus_cmd(
          content_id~,
          focus_target~,
          toggle_id~,
          was_open~,
        ),
        open_and_position_menu_cmd(
          content_id~,
          anchor~,
          placement~,
          initial_focus~,
        ),
        if was_open {
          @cmd.none
        } else {
          notify_open_change(on_open_change, true)
        },
      ])
      (next_model, cmd)
    }
    ToggleElement(target~, element_id~, placement~) =>
      match model.session {
        Some(cur) if cur.toggle_id == Some(element_id) =>
          update_model(
            content_id~,
            focus_target~,
            on_open_change~,
            model,
            Close(restore_focus=true),
          )
        _ =>
          update_model(
            content_id~,
            focus_target~,
            on_open_change~,
            model,
            Open(
              target~,
              anchor=Element(element_id),
              toggle_id=Some(element_id),
              placement~,
              focus_last=false,
            ),
          )
      }
    Close(restore_focus~) =>
      match model.session {
        None => (model, @cmd.none)
        Some(_) =>
          (
            { ..model, session: None, },
            @cmd.batch([
              restore_focus_cmd(
                content_id~,
                focus_target~,
                restore=restore_focus,
              ),
              notify_open_change(on_open_change, false),
            ]),
          )
      }
    Reposition =>
      match model.session {
        None => (model, @cmd.none)
        Some(cur) =>
          (
            model,
            open_and_position_menu_cmd(
              content_id~,
              anchor=cur.anchor,
              placement=cur.placement,
              initial_focus=NoFocus,
            ),
          )
      }
  }
}

///|
test "update_model handles Element and Point open, switch, toggle, focus_last, and idempotent close" {
  let focus_target = Ref(None)
  let transitions : Array[Bool] = []
  let on_open_change : ((Bool) -> @cmd.Cmd)? = Some(open => {
    transitions.push(open)
    @cmd.none
  })
  let m0 : Model[String] = initial_model()

  // Closing while closed is an idempotent no-op.
  let (m_closed, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change~,
    m0,
    Close(restore_focus=true),
  )
  @debug.assert_eq(m_closed.session is None, true)
  @debug.assert_eq(transitions, [])

  // ToggleElement opens row-1 anchored to btn-1 and notifies true.
  let (m1, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change~,
    m0,
    ToggleElement(
      target="row-1",
      element_id="btn-1",
      placement=default_placement(side=Bottom, align=End),
    ),
  )
  guard m1.session is Some(s1) else { fail("expected open session") }
  @debug.assert_eq(s1.target, "row-1")
  @debug.assert_eq(s1.anchor, Element("btn-1"))
  @debug.assert_eq(s1.toggle_id, Some("btn-1"))
  @debug.assert_eq(s1.rev, 1)
  @debug.assert_eq(transitions, [true])

  // Switching directly to row-2 via Point keeps menu open without duplicate notification.
  let (m2, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change~,
    m1,
    Open(
      target="row-2",
      anchor=Point(240, 310),
      toggle_id=None,
      placement=default_placement(margin=8),
      focus_last=true,
    ),
  )
  guard m2.session is Some(s2) else { fail("expected open session") }
  @debug.assert_eq(s2.target, "row-2")
  @debug.assert_eq(s2.anchor, Point(240, 310))
  @debug.assert_eq(s2.toggle_id, None)
  @debug.assert_eq(s2.rev, 2)
  @debug.assert_eq(transitions, [true])

  // Toggling a different button switches to btn-2.
  let (m3, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change~,
    m2,
    ToggleElement(
      target="row-2",
      element_id="btn-2",
      placement=default_placement(),
    ),
  )
  guard m3.session is Some(s3) else { fail("expected open session") }
  @debug.assert_eq(s3.anchor, Element("btn-2"))
  @debug.assert_eq(s3.rev, 3)
  @debug.assert_eq(transitions, [true])

  // Toggling the same button closes and notifies false.
  let (m4, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change~,
    m3,
    ToggleElement(
      target="row-2",
      element_id="btn-2",
      placement=default_placement(),
    ),
  )
  @debug.assert_eq(m4.session is None, true)
  @debug.assert_eq(m4.next_rev, 3)
  @debug.assert_eq(transitions, [true, false])
}

///|
test "Reposition preserves the session and an element anchor alone does not toggle" {
  let focus_target = Ref(None)
  let m0 : Model[String] = initial_model()
  let (m_open, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change=None,
    m0,
    Open(
      target="s1",
      anchor=Element("btn-s1"),
      toggle_id=None,
      placement=default_placement(),
      focus_last=false,
    ),
  )
  let (m_repositioned, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change=None,
    m_open,
    Reposition,
  )
  @debug.assert_eq(m_repositioned == m_open, true)
  // A keyboard context menu uses the row for placement, not as a toggle.
  guard m_repositioned.session is Some(context) else {
    fail("expected context menu")
  }
  @debug.assert_eq(context.toggle_id, None)
  let (m_button, _) = update_model(
    content_id="m-content",
    focus_target~,
    on_open_change=None,
    m_repositioned,
    ToggleElement(
      target="s1",
      element_id="btn-s1",
      placement=default_placement(),
    ),
  )
  guard m_button.session is Some(button) else { fail("expected button menu") }
  @debug.assert_eq(button.anchor, context.anchor)
  @debug.assert_eq(button.toggle_id, Some("btn-s1"))
}
