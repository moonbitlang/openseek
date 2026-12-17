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
