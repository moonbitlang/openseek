///|
let noop_emit : @cmd.Emit[@browser_chrome.Msg] = Emit(_ => @cmd.none)

///|
let default_geo : @browser_chrome.Geometry = {
  desired: 1,
  sidebar_open: true,
  narrow: false,
  terminal_open: false,
  right_panel_expanded: false,
  tree_layout: "right-sidebar",
}

///|
let default_rect : @preview.Rect = { x: 480, y: 46, width: 640, height: 700, }

///|
let default_owner : @interop.ConversationIdentity = @interop.Host({
  channel: Local,
  session: "chat-1",
})

///|
let sample_element : @protocol.BrowserElement = {
  url: "https://example.test",
  title: "Demo",
  tag: "button",
  selector: Some("#buy"),
  text: "Buy",
  html: "<button id=\"buy\">Buy</button>",
}

///|
/// Run one transition twice to verify purity and idempotence.
fn step(
  state : @browser_chrome.State,
  msg : @browser_chrome.Msg,
  preview~ : @preview.State = @preview.State::empty(),
  active_browser? : Int32,
  desired? : Int32,
  is_desktop~ : Bool = true,
  owner? : @interop.ConversationIdentity,
  can_compose~ : Bool = true,
) -> (@browser_chrome.State, @preview.State, @browser_chrome.Effect?) raise {
  let (_, once, preview_once, effect_once) = state.update(
    noop_emit,
    msg,
    preview~,
    active_browser?,
    desired?,
    is_desktop~,
    owner?,
    can_compose~,
  )
  let (_, twice, preview_twice, effect_twice) = state.update(
    noop_emit,
    msg,
    preview~,
    active_browser?,
    desired?,
    is_desktop~,
    owner?,
    can_compose~,
  )
  assert_true(once == twice)
  assert_true(preview_once == preview_twice)
  assert_true(effect_once == effect_twice)
  (once, preview_once, effect_once)
}

///|
test "pane sync requests measurement once per geometry and retires hidden views" {
  let initial = @browser_chrome.State()
  assert_true(initial.shown() is None && initial.rect() is None)
  let (_, still_idle) = initial.sync(noop_emit, None)
  assert_true(still_idle == initial)
  let (_, pending) = initial.sync(noop_emit, Some(default_geo))
  assert_true(pending.shown() is None && pending != initial)
  let (_, pending_again) = pending.sync(noop_emit, Some(default_geo))
  assert_true(pending_again == pending)
  // Leaving the screen before measurement lands clears pending geometry.
  let (_, cleared) = pending.sync(noop_emit, None)
  assert_true(cleared == initial)
  // Measuring places the view; layout changes re-arm; hiding clears all.
  let (placed, _, effect) = step(
    pending,
    PaneMeasured(rect=default_rect),
    desired=1,
  )
  assert_true(effect is None && placed.shown() == Some(1))
  assert_true(placed.rect() == Some(default_rect))
  let (_, settled) = placed.sync(noop_emit, Some(default_geo))
  assert_true(settled == placed)
  let (_, changed) = placed.sync(
    noop_emit,
    Some({ ..default_geo, sidebar_open: false, }),
  )
  assert_true(changed != placed && changed.shown() == Some(1))
  let (_, hidden) = placed.sync(noop_emit, None)
  assert_true(hidden == initial)
}

///|
test "pane measurement ignores stale or zero rects and switches shown views" {
  let initial = @browser_chrome.State()
  let (unwanted, _, _) = step(initial, PaneMeasured(rect=default_rect))
  assert_true(unwanted == initial)
  for
    empty in (
      [
        { ..default_rect, width: 0, },
        { ..default_rect, height: 0, },
        { x: 0, y: 0, width: 0, height: 0, },
      ] : Array[@preview.Rect]) {
    let (ignored, _, _) = step(initial, PaneMeasured(rect=empty), desired=1)
    assert_true(ignored == initial)
  }
  let (first, _, _) = step(initial, PaneMeasured(rect=default_rect), desired=1)
  let (repeat, _, _) = step(first, PaneMeasured(rect=default_rect), desired=1)
  assert_true(repeat == first)
  let (after_zero, _, _) = step(
    first,
    PaneMeasured(rect={ ..default_rect, width: 0, }),
    desired=1,
  )
  assert_true(after_zero == first)
  let next_rect : @preview.Rect = { ..default_rect, x: 300, width: 800, }
  let (second, _, _) = step(first, PaneMeasured(rect=next_rect), desired=2)
  assert_true(second.shown() == Some(2) && second.rect() == Some(next_rect))
}

///|
test "close_tab and reset_pane_for_reuse preserve unrelated shown views" {
  let (shown_two, _, _) = step(
    @browser_chrome.State(),
    PaneMeasured(rect=default_rect),
    desired=2,
  )
  let (_, bg_closed) = shown_two.close_tab(1)
  assert_true(bg_closed == shown_two)
  let (_, active_closed) = shown_two.close_tab(2)
  assert_true(active_closed.shown() is None && active_closed.rect() is None)
  let reused_same = shown_two.reset_pane_for_reuse(2)
  assert_true(reused_same.shown() is None && reused_same.rect() is None)
  let reused_other = shown_two.reset_pane_for_reuse(1)
  assert_true(reused_other.shown() == Some(2) && reused_other.rect() is None)
}

///|
test "address submit normalizes drafts, ignores invalid input, and resets placed tabs" {
  let (blank, id) = @preview.open_page(@preview.State::empty())
  let (state, edited, edit_effect) = step(
    @browser_chrome.State(),
    AddressEdited("localhost:5173"),
    preview=blank,
    active_browser=id,
  )
  assert_true(edit_effect is None)
  let (opened, opened_preview, opened_effect) = step(
    state,
    NavigateSubmitted,
    preview=edited,
    active_browser=id,
    owner=default_owner,
  )
  assert_true(opened_effect is Some(BeginEditorNavigation) && opened == state)
  assert_eq(
    @preview.page(opened_preview, id).unwrap().url,
    Some("http://localhost:5173"),
  )
  for bad in ["two words", "http://"] {
    let (_, bad_preview, _) = step(
      opened,
      AddressEdited(bad),
      preview=opened_preview,
      active_browser=id,
    )
    let (same, same_preview, bad_effect) = step(
      opened,
      NavigateSubmitted,
      preview=bad_preview,
      active_browser=id,
      owner=default_owner,
    )
    assert_true(bad_effect is None && same == opened)
    assert_eq(
      @preview.page(same_preview, id).unwrap().url,
      Some("http://localhost:5173"),
    )
  }
  let (placed, _, _) = step(
    opened,
    PaneMeasured(rect=default_rect),
    preview=opened_preview,
    desired=id,
  )
  let (_, next_draft, _) = step(
    placed,
    AddressEdited("https://github.com/moonbit"),
    preview=opened_preview,
    active_browser=id,
  )
  let (navigated, nav_preview, nav_effect) = step(
    placed,
    NavigateSubmitted,
    preview=next_draft,
    active_browser=id,
    owner=default_owner,
  )
  assert_true(nav_effect is Some(BeginEditorNavigation))
  assert_true(navigated.shown() is None && navigated.rect() is None)
  assert_eq(
    @preview.page(nav_preview, id).unwrap().url,
    Some("https://github.com/moonbit"),
  )
  let (err_state, _, err_effect) = step(
    @browser_chrome.State(),
    HostError("bridge closed"),
  )
  assert_true(err_state == @browser_chrome.State())
  assert_true(err_effect is Some(NotifyError("bridge closed")))
}

///|
test "annotation lifecycle starts, picks, fails, cancels, and reconciles" {
  let (preview, id) = @preview.open_page(
    @preview.State::empty(),
    url="https://example.test",
  )
  let (blocked, _, blocked_effect) = step(
    @browser_chrome.State(),
    Annotation(Start),
    preview~,
    active_browser=id,
    owner=default_owner,
    can_compose=false,
  )
  assert_true(blocked.annotation() is Idle)
  assert_true(
    blocked_effect
    is Some(NotifyError("Open a chat before adding a browser annotation.")),
  )
  let (selecting, _, start_effect) = step(
    @browser_chrome.State(),
    Annotation(Start),
    preview~,
    active_browser=id,
    owner=default_owner,
  )
  assert_true(start_effect is None && selecting.annotation() is Selecting)
  guard selecting.annotation_request() is Some(request) else {
    fail("selection did not assign a request id")
  }
  // Stale request is ignored; valid pick attaches and clears; duplicate is ignored.
  let (stale, _, stale_effect) = step(
    selecting,
    Annotation(Picked(request="stale", Ok(Selected(sample_element)))),
    preview~,
    desired=id,
    owner=default_owner,
  )
  assert_true(stale == selecting && stale_effect is None)
  let pick = @browser_chrome.Msg::Annotation(
    Picked(request~, Ok(Selected(sample_element))),
  )
  let (attached, _, attach_effect) = step(
    selecting,
    pick,
    preview~,
    desired=id,
    owner=default_owner,
  )
  assert_true(
    attached.annotation() is Idle && attached.annotation_request() is None,
  )
  assert_true(
    attach_effect
    is Some(AttachAnnotation(owner=found_owner, codex=false, element=found)) &&
    found_owner == default_owner &&
    found == sample_element,
  )
  let (dup, _, dup_effect) = step(
    attached,
    pick,
    preview~,
    desired=id,
    owner=default_owner,
  )
  assert_true(dup == attached && dup_effect is None)
  // Failure, cancel, preview navigation, and conversation-switch reconcile.
  let (failed, _, _) = step(
    selecting,
    Annotation(Picked(request~, Err("cancelled by page"))),
    preview~,
    desired=id,
    owner=default_owner,
  )
  assert_true(failed.annotation() is Failed("cancelled by page"))
  let (cancelled, _, _) = step(selecting, Annotation(Cancel), preview~)
  assert_true(cancelled.annotation() is Idle)
  let (_, still_selecting) = selecting.on_preview_msg(
    LoadingChanged(id~, loading=false),
    dark=false,
  )
  assert_true(still_selecting.annotation() is Selecting)
  let (_, after_nav) = selecting.on_preview_msg(
    LoadingChanged(id~, loading=true),
    dark=false,
  )
  assert_true(after_nav.annotation() is Idle)
  let (_, kept) = selecting.reconcile_annotation(
    owner=default_owner,
    codex=false,
    desired=id,
  )
  assert_true(kept == selecting)
  let (_, switched) = selecting.reconcile_annotation(
    owner=@interop.Host({ channel: Local, session: "other-chat", }),
    codex=false,
    desired=id,
  )
  assert_true(switched.annotation() is Idle)
}

///|
test "browser event policy drops ERR_ABORTED but keeps real failures" {
  assert_true(
    @browser_chrome.classify_event(
      LoadFailed(
        id=1,
        url="https://www.baidu.com/s?wd=x",
        code=-3,
        text="ERR_ABORTED",
      ),
    )
    is None,
  )
  assert_true(
    @browser_chrome.classify_event(
      RendererProcessTerminated(
        id=1,
        url="https://www.baidu.com/s?wd=x",
        code=-3,
        text="Renderer process terminated (status 3): killed",
      ),
    )
    is Some(
      Preview(
        LoadFailed(
          id=1,
          text="Renderer process terminated (status 3): killed",
          ..
        ),
      ),
    ),
  )
  assert_true(
    @browser_chrome.classify_event(
      LoadFailed(
        id=1,
        url="http://127.0.0.1:5173/",
        code=-102,
        text="ERR_CONNECTION_REFUSED",
      ),
    )
    is Some(Preview(LoadFailed(id=1, url="http://127.0.0.1:5173/", ..))),
  )
  assert_true(
    @browser_chrome.classify_event(
      Navigated(id=2, url="https://www.google.com/"),
    )
    is Some(Preview(Navigated(id=2, url="https://www.google.com/"))),
  )
  assert_true(
    @browser_chrome.classify_event(
      OpenRequested(
        request="req-1",
        session="chat-1",
        url="https://example.test",
      ),
    )
    is Some(
      OpenRequested(
        request="req-1",
        session="chat-1",
        url="https://example.test",
      ),
    ),
  )
}
