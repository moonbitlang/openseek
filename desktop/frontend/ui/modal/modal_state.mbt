///|
#derive(Eq)
priv struct Session[T] {
  target : T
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
  Open(target~ : T, trigger_id~ : String?, initial_focus_id~ : String?)
  Toggle(target~ : T, trigger_id~ : String?, initial_focus_id~ : String?)
  Close(restore_focus~ : Bool)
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
fn closedby_attr(close_on_escape~ : Bool, close_on_backdrop~ : Bool) -> String {
  match (close_on_escape, close_on_backdrop) {
    (true, true) => "any"
    (true, false) => "closerequest"
    (false, _) => "none"
  }
}

///|
fn is_point_outside_rect(
  x~ : Double,
  y~ : Double,
  left~ : Double,
  top~ : Double,
  width~ : Double,
  height~ : Double,
) -> Bool {
  if width <= 0.0 || height <= 0.0 {
    return false
  }
  x < left || x > left + width || y < top || y > top + height
}

///|
fn[T] update_model(
  content_id~ : String,
  latest_rev~ : Ref[Int32],
  focus_target~ : Ref[ReturnFocus],
  backdrop_armed~ : Ref[Bool],
  on_open_change~ : ((Bool) -> @cmd.Cmd)?,
  model : Model[T],
  msg : Msg[T],
) -> (Model[T], @cmd.Cmd) {
  match msg {
    Open(target~, trigger_id~, initial_focus_id~) => {
      let was_open = model.session is Some(_)
      let rev = model.next_rev + 1
      let next_session : Session[T] = { target, rev, }
      let next_model : Model[T] = {
        session: Some(next_session),
        next_rev: rev,
      }
      let cmd = @cmd.batch([
        capture_return_focus_cmd(
          content_id~,
          rev~,
          latest_rev~,
          focus_target~,
          trigger_id~,
          was_open~,
        ),
        open_modal_cmd(
          content_id~,
          rev~,
          latest_rev~,
          initial_focus_id~,
          backdrop_armed~,
        ),
        if was_open {
          @cmd.none
        } else {
          notify_open_change(on_open_change, true)
        },
      ])
      (next_model, cmd)
    }
    Toggle(target~, trigger_id~, initial_focus_id~) =>
      match model.session {
        Some(_) =>
          update_model(
            content_id~,
            latest_rev~,
            focus_target~,
            backdrop_armed~,
            on_open_change~,
            model,
            Close(restore_focus=true),
          )
        None =>
          update_model(
            content_id~,
            latest_rev~,
            focus_target~,
            backdrop_armed~,
            on_open_change~,
            model,
            Open(target~, trigger_id~, initial_focus_id~),
          )
      }
    Close(restore_focus~) =>
      match model.session {
        None => (model, @cmd.none)
        Some(_) => {
          let rev = model.next_rev + 1
          (
            { session: None, next_rev: rev, },
            @cmd.batch([
              mark_rev_cmd(rev~, latest_rev~),
              restore_focus_cmd(
                content_id~,
                rev~,
                latest_rev~,
                focus_target~,
                backdrop_armed~,
                restore=restore_focus,
              ),
              notify_open_change(on_open_change, false),
            ]),
          )
        }
      }
  }
}

///|
test "update_model handles open, retarget, toggle, and idempotent close" {
  let latest_rev = Ref(0)
  let focus_target = Ref(empty_return_focus())
  let backdrop_armed = Ref(false)
  let transitions : Array[Bool] = []
  let on_open_change : ((Bool) -> @cmd.Cmd)? = Some(open => {
    transitions.push(open)
    @cmd.none
  })
  let m0 : Model[String] = initial_model()

  // Closing while closed is an idempotent no-op.
  let (m_closed, _) = update_model(
    content_id="d-content",
    latest_rev~,
    focus_target~,
    backdrop_armed~,
    on_open_change~,
    m0,
    Close(restore_focus=true),
  )
  @debug.assert_eq(m_closed.session is None, true)
  @debug.assert_eq(transitions, [])

  // Opening transitions None -> Some and notifies true.
  let (m1, _) = update_model(
    content_id="d-content",
    latest_rev~,
    focus_target~,
    backdrop_armed~,
    on_open_change~,
    m0,
    Open(target="settings", trigger_id=Some("open-btn"), initial_focus_id=None),
  )
  guard m1.session is Some(s1) else { fail("expected open session") }
  @debug.assert_eq(s1.target, "settings")
  @debug.assert_eq(s1.rev, 1)
  @debug.assert_eq(transitions, [true])

  // Retargeting while open updates target without duplicate notification.
  let (m2, _) = update_model(
    content_id="d-content",
    latest_rev~,
    focus_target~,
    backdrop_armed~,
    on_open_change~,
    m1,
    Open(
      target="skills",
      trigger_id=None,
      initial_focus_id=Some("skills-search"),
    ),
  )
  guard m2.session is Some(s2) else { fail("expected open session") }
  @debug.assert_eq(s2.target, "skills")
  @debug.assert_eq(s2.rev, 2)
  @debug.assert_eq(transitions, [true])

  // Toggle while open closes, advances rev, and notifies false.
  let (m3, _) = update_model(
    content_id="d-content",
    latest_rev~,
    focus_target~,
    backdrop_armed~,
    on_open_change~,
    m2,
    Toggle(target="skills", trigger_id=None, initial_focus_id=None),
  )
  @debug.assert_eq(m3.session is None, true)
  @debug.assert_eq(m3.next_rev, 3)
  @debug.assert_eq(transitions, [true, false])

  // Toggle while closed opens again and advances rev.
  let (m4, _) = update_model(
    content_id="d-content",
    latest_rev~,
    focus_target~,
    backdrop_armed~,
    on_open_change~,
    m3,
    Toggle(target="shortcuts", trigger_id=None, initial_focus_id=None),
  )
  guard m4.session is Some(s4) else { fail("expected reopened session") }
  @debug.assert_eq(s4.target, "shortcuts")
  @debug.assert_eq(s4.rev, 4)
  @debug.assert_eq(transitions, [true, false, true])

  // Explicit close transitions to None and repeated close is idempotent.
  let (m5, _) = update_model(
    content_id="d-content",
    latest_rev~,
    focus_target~,
    backdrop_armed~,
    on_open_change~,
    m4,
    Close(restore_focus=false),
  )
  @debug.assert_eq(m5.session is None, true)
  @debug.assert_eq(m5.next_rev, 5)
  let (m6, _) = update_model(
    content_id="d-content",
    latest_rev~,
    focus_target~,
    backdrop_armed~,
    on_open_change~,
    m5,
    Close(restore_focus=true),
  )
  @debug.assert_eq(m6.session is None, true)
  @debug.assert_eq(m6.next_rev, 5)
  @debug.assert_eq(transitions, [true, false, true, false])
}

///|
test "closedby_attr maps escape and backdrop dismissal policies" {
  @debug.assert_eq(
    closedby_attr(close_on_escape=true, close_on_backdrop=true),
    "any",
  )
  @debug.assert_eq(
    closedby_attr(close_on_escape=true, close_on_backdrop=false),
    "closerequest",
  )
  @debug.assert_eq(
    closedby_attr(close_on_escape=false, close_on_backdrop=true),
    "none",
  )
  @debug.assert_eq(
    closedby_attr(close_on_escape=false, close_on_backdrop=false),
    "none",
  )
}

///|
test "is_point_outside_rect detects backdrop hits and ignores empty rects" {
  // Inside and on edges are not outside.
  @debug.assert_eq(
    is_point_outside_rect(
      x=150.0,
      y=150.0,
      left=100.0,
      top=100.0,
      width=200.0,
      height=100.0,
    ),
    false,
  )
  @debug.assert_eq(
    is_point_outside_rect(
      x=100.0,
      y=200.0,
      left=100.0,
      top=100.0,
      width=200.0,
      height=100.0,
    ),
    false,
  )
  // Outside on each side.
  @debug.assert_eq(
    is_point_outside_rect(
      x=99.0,
      y=150.0,
      left=100.0,
      top=100.0,
      width=200.0,
      height=100.0,
    ),
    true,
  )
  @debug.assert_eq(
    is_point_outside_rect(
      x=301.0,
      y=150.0,
      left=100.0,
      top=100.0,
      width=200.0,
      height=100.0,
    ),
    true,
  )
  @debug.assert_eq(
    is_point_outside_rect(
      x=150.0,
      y=99.0,
      left=100.0,
      top=100.0,
      width=200.0,
      height=100.0,
    ),
    true,
  )
  @debug.assert_eq(
    is_point_outside_rect(
      x=150.0,
      y=201.0,
      left=100.0,
      top=100.0,
      width=200.0,
      height=100.0,
    ),
    true,
  )
  // Zero-sized rect (detached or synthetic click) never counts as outside.
  @debug.assert_eq(
    is_point_outside_rect(
      x=0.0,
      y=0.0,
      left=0.0,
      top=0.0,
      width=0.0,
      height=0.0,
    ),
    false,
  )
}
