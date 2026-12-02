///|
fn maximized_terminal_for_task_status() -> @terminal.State {
  let emit : @cmd.Emit[@terminal.Msg] = @cmd.Emit(_ => @cmd.none)
  let input = @terminal.Input(
    ctx=@terminal.Ctx(
      channel=Local,
      session="desktop-test",
      placement=Some(@interop.Scratch(root=None)),
      dark_mode=false,
      connected=false,
    ),
    live_channels=[],
    has_devices=true,
  )
  let (_, open) = @terminal.State::empty().handle(
    emit,
    @terminal.ToggleTerminal,
    input,
  )
  open.handle(emit, @terminal.ToggleMaximized, input).1
}

///|
test "OpenSeek completion behind a maximized terminal stays unread until revealed" {
  let dispatch = test_dispatch()
  let model = {
    ..running_model(),
    window_focused: true,
    terminal: maximized_terminal_for_task_status(),
  }
  let (_, completed) = update_dev(
    dispatch,
    Finished(run_id="r7", status="finished", answer=Some("done")),
    model,
  )
  assert_true(completed.active().unseen_finish)
  for msg in [@terminal.ToggleMaximized, @terminal.ToggleTerminal] {
    let (_, revealed) = update(dispatch, Terminal(msg), completed)
    assert_false(revealed.active().unseen_finish)
    assert_true(revealed.transcript_is_visible())
  }
}

///|
test "CeilingContinue stays silent while CeilingContinuePaused surfaces cause notices" {
  let base = running_model().active()
  let (toast_continue, _) = apply_engine_event(
    base,
    CeilingContinue,
    Some("r7"),
  )
  assert_eq(toast_continue, None)
  for
    (reason, expected) in [
      (
        "Compaction failed", "Auto-continuation paused (Compaction failed): retry or start a new session.",
      ),
      (
        "Headroom < 20%", "Auto-continuation paused (Headroom < 20%): split the task or start a new session.",
      ),
      (
        "Stalled", "Auto-continuation paused (Stalled): inspect trailing calls or steer the next step.",
      ),
    ] {
    let (toast_paused, _) = apply_engine_event(
      base,
      CeilingContinuePaused(reason),
      Some("r7"),
    )
    assert_eq(toast_paused, Some(expected))
  }
}

///|
test "Codex outcomes behind a maximized terminal stay unread until revealed" {
  let dispatch = test_dispatch()
  let context : @codex.SidebarContext = {
    channel: Local,
    selected: true,
    registered_projects: ["/workspace"],
  }
  for
    (wire_status, expected) in [
      ("completed", @conversation.CompletedMark),
      ("failed", @conversation.FailedMark),
    ] {
    let model = {
      ..test_model(),
      screen: Codex,
      window_focused: true,
      terminal: maximized_terminal_for_task_status(),
      codex: @codex.State::from_thread_snapshot({
        "thread": {
          "id": "task-a",
          "cwd": "/workspace",
          "projectRoot": "/workspace",
          "status": { "type": "active" },
          "turns": [{ "id": "turn-a", "status": "inProgress", "items": [] }],
        },
      }),
    }
    let (_, completed) = update(
      dispatch,
      Codex(
        channel=Local,
        @codex.Msg::notification(
          "turn/completed",
          {
            "threadId": "task-a",
            "turn": { "id": "turn-a", "status": wire_status, "items": [] },
          },
          1,
        ),
      ),
      model,
    )
    let rows = completed.codex.project_conversations(context, "/workspace")
    assert_eq(rows[0].input.run_mark, expected)
    for msg in [@terminal.ToggleMaximized, @terminal.ToggleTerminal] {
      let (_, revealed) = update(dispatch, Terminal(msg), completed)
      let rows = revealed.codex.project_conversations(context, "/workspace")
      assert_true(rows[0].input.run_mark is @conversation.NoRunMark)
      assert_true(revealed.transcript_is_visible())
    }
  }
}

///|
test "Codex outcomes remain unread while the editor covers the transcript" {
  let dispatch = test_dispatch()
  let context : @codex.SidebarContext = {
    channel: Local,
    selected: true,
    registered_projects: ["/workspace"],
  }
  for
    (wire_status, expected) in [
      ("completed", @conversation.CompletedMark),
      ("failed", @conversation.FailedMark),
    ] {
    for (narrow, expanded) in [(false, true), (true, false), (true, true)] {
      let model = {
        ..test_model(),
        screen: Codex,
        window_focused: true,
        narrow,
        right_panel_open: true,
        right_panel_expanded: expanded,
        codex: @codex.State::from_thread_snapshot({
          "thread": {
            "id": "task-a",
            "cwd": "/workspace",
            "projectRoot": "/workspace",
            "status": { "type": "active" },
            "turns": [{ "id": "turn-a", "status": "inProgress", "items": [] }],
          },
        }),
      }
      let (_, completed) = update(
        dispatch,
        Codex(
          channel=Local,
          @codex.Msg::notification(
            "turn/completed",
            {
              "threadId": "task-a",
              "turn": { "id": "turn-a", "status": wire_status, "items": [] },
            },
            1,
          ),
        ),
        model,
      )
      let rows = completed.codex.project_conversations(context, "/workspace")
      assert_eq(rows[0].input.run_mark, expected)
      if !narrow || !expanded {
        let reveal = if expanded {
          ToggleRightPanelExpanded
        } else {
          ViewportResized(width=1280)
        }
        let (_, restored) = update(dispatch, reveal, completed)
        let rows = restored.codex.project_conversations(context, "/workspace")
        assert_true(rows[0].input.run_mark is @conversation.NoRunMark)
      }
      let (_, revealed) = update(dispatch, ToggleRightPanel, completed)
      let rows = revealed.codex.project_conversations(context, "/workspace")
      assert_true(rows[0].input.run_mark is @conversation.NoRunMark)
    }
  }
}

///|
test "Codex outcomes are read when the transcript remains visible beside the editor" {
  let model = {
    ..test_model(),
    screen: Codex,
    window_focused: true,
    narrow: false,
    right_panel_open: true,
    right_panel_expanded: false,
    codex: @codex.State::from_thread_snapshot({
      "thread": {
        "id": "task-a",
        "cwd": "/workspace",
        "projectRoot": "/workspace",
        "status": { "type": "active" },
        "turns": [{ "id": "turn-a", "status": "inProgress", "items": [] }],
      },
    }),
  }
  let (_, completed) = update(
    test_dispatch(),
    Codex(
      channel=Local,
      @codex.Msg::notification(
        "turn/completed",
        {
          "threadId": "task-a",
          "turn": { "id": "turn-a", "status": "completed", "items": [] },
        },
        1,
      ),
    ),
    model,
  )
  let rows = completed.codex.project_conversations(
    { channel: Local, selected: true, registered_projects: ["/workspace"], },
    "/workspace",
  )
  assert_true(rows[0].input.run_mark is @conversation.NoRunMark)
}

///|
test "OpenSeek outcomes remain unread while the editor covers the transcript" {
  let dispatch = test_dispatch()
  for (narrow, expanded) in [(false, true), (true, false), (true, true)] {
    let model = {
      ..running_model(),
      window_focused: true,
      narrow,
      right_panel_open: true,
      right_panel_expanded: expanded,
    }
    let (_, completed) = update_dev(
      dispatch,
      Finished(run_id="r7", status="finished", answer=Some("done")),
      model,
    )
    assert_true(
      session_component_input(completed, Local, "desktop-test", "Task A").run_mark
      is @conversation.CompletedMark,
    )
    let (_, revealed) = update(dispatch, ToggleRightPanel, completed)
    assert_true(
      session_component_input(revealed, Local, "desktop-test", "Task A").run_mark
      is @conversation.NoRunMark,
    )
  }
}
