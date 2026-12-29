///|
fn Input::fixture(task : String) -> Input {
  let owner : @interop.ConversationKey = {
    channel: @interop.ChannelId::Local,
    session: "composer-test",
  }
  {
    identity: { owner: @interop.Host(owner), archive_generation: 0, },
    draft: { images: [], task, mentions: [], },
    turn_id: None,
    goal: { draft: None, standing: None, pending: None, },
    toolbar_commands: true,
    slash_commands: [],
    shell: ShellOff,
    history: [],
    workspace: Some(Directory(@common.Uri::file("/workspace"))),
    cloud_access: None,
    staged_attachments: [],
    installed_skills: [],
    context_generation: 0,
    submission_sequence: 0,
    detach_pending_submission: false,
    entry_changes: [],
    prediction_source: None,
    prediction: None,
    file_candidates: [],
    open_files: [],
    active_file: None,
    file_index: FileIndexReady(epoch=0, truncated=false),
    presentation: {
      images_enabled: false,
      context: [],
      status: [],
      placeholder: "Prompt",
      disabled: false,
      starting: false,
      primary_action: Send(available=true),
    },
  }
}

///|
fn Msg::test_emit() -> @cmd.Emit[Msg] {
  @cmd.Emit(_ => @cmd.none)
}

///|
fn Action::test_emit() -> @cmd.Emit[Action] {
  @cmd.Emit(_ => @cmd.none)
}

///|
fn[T] Menu::length(self : Menu[T]) -> Int32 {
  self.items.length()
}

///|
test "native edits follow the active entry across unrelated archives and reject a retired entry" {
  let original = Input::fixture("我的草稿")
  let model = Model(original)
  let other = @interop.Cloud(account="a", session="other")
  let unrelated = {
    ..original,
    identity: { ..original.identity, archive_generation: 1, },
    entry_changes: [Retire(other)],
  }
  let edit = NativeControl(
    original.identity,
    goal=false,
    TextChanged("选词完成"),
  )
  let (model, _) = model.update(
    unrelated,
    edit,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_eq(model.active(unrelated).draft.task, "选词完成")
  let reopened = {
    ..unrelated,
    identity: { ..original.identity, archive_generation: 2, },
    entry_changes: [Retire(other), Retire(original.identity.owner)],
  }
  let (model, _) = model.update(
    reopened,
    edit,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_eq(model.active(reopened).draft.task, original.draft.task)
}

///|
test "a running draft keeps Stop beside Steer" {
  let base = Input::fixture("steer while running")
  let input = {
    ..base,
    presentation: {
      ..base.presentation,
      primary_action: Running(
        steer_available=true,
        can_stop=true,
        submit=Steer,
        queue_available=true,
      ),
    },
  }
  let actions = Model(input).active(input).action_buttons(input)
  assert_eq(actions.map(action => action.dom_id()), ["stop", "send"])
}

///|
test "a delayed Stop button cannot cancel the newly selected conversation" {
  let first = Input::fixture("original")
  let next = {
    ..first,
    identity: {
      ..first.identity,
      owner: @interop.Cloud(account="a", session="next"),
    },
    presentation: {
      ..first.presentation,
      primary_action: Running(
        steer_available=true,
        can_stop=true,
        submit=Steer,
        queue_available=true,
      ),
    },
  }
  let actions : Array[Action] = []
  let capture = @cmd.Emit(action => {
    actions.push(action)
    @cmd.none
  })
  let model = Model(next)
  ignore(
    model.update(
      next,
      ActionPressed(first.identity, StopRun),
      Msg::test_emit(),
      capture,
    ),
  )
  assert_true(actions.is_empty())
  ignore(
    model.update(
      next,
      ActionPressed(next.identity, StopRun),
      Msg::test_emit(),
      capture,
    ),
  )
  assert_true(
    actions is [StopRequested(identity~)] && identity == next.identity,
  )
}

///|
test "a run that cannot take a follow-up yet keeps the submit action in Send's place" {
  let base = Input::fixture("follow up as the run starts")
  let buttons = (action : PrimaryAction) => {
    let input = {
      ..base,
      presentation: { ..base.presentation, primary_action: action, },
    }
    Model(input)
    .active(input)
    .action_buttons(input)
    .map(button => (button.dom_id(), button.disabled))
  }
  assert_eq(buttons(Send(available=false)), [("send", true)])
  // Stop is added before the submit action; it never takes the place a press
  // aimed at Send lands on.
  assert_eq(
    buttons(
      Running(
        steer_available=false,
        can_stop=true,
        submit=Steer,
        queue_available=false,
      ),
    ),
    [("stop", false), ("send", true)],
  )
  assert_eq(
    buttons(
      Running(
        steer_available=true,
        can_stop=true,
        submit=Steer,
        queue_available=true,
      ),
    ),
    [("stop", false), ("send", false)],
  )
}

///|
test "typing is local, pure, and idempotent" {
  let input = Input::fixture("")
  let initial = Model(input)
  let (once, _) = initial.update(
    input,
    TextChanged("a local draft"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let (twice, _) = initial.update(
    input,
    TextChanged("a local draft"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(once == twice)
  inspect(input.draft.task, content="")
  inspect(once.active(input).draft.task, content="a local draft")
}

///|
test "each conversation keeps an independent local draft" {
  let first = Input::fixture("")
  let second_owner : @interop.ConversationKey = {
    channel: @interop.ChannelId::Local,
    session: "composer-second",
  }
  let second = {
    ..first,
    identity: { owner: @interop.Host(second_owner), archive_generation: 0, },
  }
  let (with_first, _) = Model(first).update(
    first,
    TextChanged("first draft"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let (with_both, _) = with_first.update(
    second,
    TextChanged("second draft"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  inspect(with_both.active(first).draft.task, content="first draft")
  inspect(with_both.active(second).draft.task, content="second draft")
}

///|
test "background retirement prevents an old draft from reviving" {
  let input = Input::fixture("")
  let (drafted, _) = Model(input).update(
    input,
    TextChanged("retired draft"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let retired = { ..input, entry_changes: [Retire(input.identity.owner)], }
  let (without_old, _) = drafted.update(
    retired,
    EntriesChanged,
    Msg::test_emit(),
    Action::test_emit(),
  )
  inspect(without_old.active(retired).draft.task, content="")
}

///|
test "file completion accepts a local candidate inside the component" {
  let input = {
    ..Input::fixture(""),
    file_candidates: [@pathx.Relative("src/main.mbt")],
  }
  let (searching, _) = Model(input).update(
    input,
    TextChanged("Inspect @main"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let entry = searching.active(input)
  guard entry.completion is Some(menu) else {
    fail("the file token should open completion")
  }
  assert_true(menu.kind is Files)
  assert_false(menu.menu.loading())
  inspect(menu.menu.length(), content="1")
  let (accepted, _) = searching.update(
    input,
    CompletionAccept,
    Msg::test_emit(),
    Action::test_emit(),
  )
  let draft = accepted.active(input).draft
  inspect(draft.task, content="Inspect ")
  assert_true(
    draft.mentions ==
    [{ ref_: @mention_context.File(path="src/main.mbt"), range: None, }],
  )
}

///|
test "a prompt slash command stays a command until sent, then sends its prompt" {
  let input = {
    ..Input::fixture(""),
    slash_commands: [
      {
        label: "/review",
        detail: "",
        command: "review",
        prompt: Some("Review it.\nFocus:"),
      },
    ],
  }
  let emitted : Array[Action] = []
  let actions = @cmd.Emit(action => {
    emitted.push(action)
    @cmd.none
  })
  let (typed, _) = Model(input).update(
    input,
    TextChanged("/rev"),
    Msg::test_emit(),
    actions,
  )
  let (accepted, _) = typed.update(
    input,
    CompletionAccept,
    Msg::test_emit(),
    actions,
  )
  inspect(accepted.active(input).draft.task, content="/review ")
  // Nothing runs on accepting it: the user adds a focus and sends.
  assert_true(emitted.all(action => !(action is SlashCommand(..))))
  fn sent(task) raise {
    emitted.clear()
    let (focused, _) = accepted.update(
      input,
      TextChanged(task),
      Msg::test_emit(),
      actions,
    )
    let (_, _) = focused.update(
      input,
      SubmitRequested,
      Msg::test_emit(),
      actions,
    )
    guard emitted is [DraftSubmitted(draft~, ..)] else {
      fail("one prompt submission expected")
    }
    draft.task
  }
  inspect(sent("/review the parser "), content="Review it.\nFocus: the parser")
  inspect(sent("/review"), content="Review it.\nFocus:")
  // Only the whole command word expands.
  inspect(sent("/reviewer"), content="/reviewer")
}

///|
test "disabled installed skills stay out of skill completion" {
  let available : @skills.Installation = {
    id: "available",
    skill: { name: "available", description: "", registry: None, },
    management: ToggleOnly,
    market: None,
    can_update: false,
    enabled: true,
  }
  let disabled = {
    ..available,
    id: "disabled",
    skill: { ..available.skill, name: "disabled", },
    enabled: false,
  }
  let input = { ..Input::fixture(""), installed_skills: [available, disabled], }
  let (typing, _) = Model(input).update(
    input,
    TextChanged("$"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let entry = typing.active(input)
  guard entry.completion is Some(menu) else {
    fail("the skill token should open completion")
  }
  assert_true(menu.kind is SkillMentions)
  assert_eq(menu.menu.length(), 1)
  assert_eq(menu.menu.items[0].label, "$available")
}

///|
test "a symbols reply settles the menu through its declared identity" {
  let input = Input::fixture("")
  let (typing, _) = Model(input).update(
    input,
    TextChanged("inspect #Sy"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let searching = typing.active(input)
  guard searching.completion is Some(open_menu) else {
    fail("the symbol token should open completion")
  }
  assert_true(open_menu.kind is Symbols)
  assert_true(open_menu.menu.loading())
  let root = @common.Uri::file("/workspace")
  let symbol : @symbols.Symbol = {
    name: "SymbolTable",
    kind: None,
    container: None,
    path: "src/table.mbt",
    range: @common.Range(1, 1, 1, 1),
  }
  let reply = SymbolsLoaded(owner=input.identity.owner, root~, query="Sy", items=[
    symbol,
  ])
  let (settled, _) = typing.update(
    input,
    reply,
    Msg::test_emit(),
    Action::test_emit(),
  )
  let (settled_again, _) = typing.update(
    input,
    reply,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(settled == settled_again)
  let entry = settled.active(input)
  guard entry.completion is Some(menu) else {
    fail("the settled menu should stay open")
  }
  assert_false(menu.menu.loading())
  inspect(menu.menu.length(), content="1")
}

///|
test "a symbols reply for another root cannot settle the menu" {
  let input = Input::fixture("")
  let (typing, _) = Model(input).update(
    input,
    TextChanged("inspect #Sy"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let symbol : @symbols.Symbol = {
    name: "SymbolTable",
    kind: None,
    container: None,
    path: "src/table.mbt",
    range: @common.Range(1, 1, 1, 1),
  }
  let (unchanged, _) = typing.update(
    input,
    SymbolsLoaded(
      owner=input.identity.owner,
      root=@common.Uri::file("/elsewhere"),
      query="Sy",
      items=[symbol],
    ),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let entry = unchanged.active(input)
  guard entry.completion is Some(menu) else {
    fail("the menu should stay open and loading")
  }
  assert_true(menu.menu.loading())
  inspect(menu.menu.length(), content="0")
}

///|
test "a context switch drops a late symbols reply instead of reopening" {
  let input = Input::fixture("")
  let (typing, _) = Model(input).update(
    input,
    TextChanged("inspect #Sy"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let switched = { ..input, context_generation: 1, }
  let (after, _) = typing.update(
    switched,
    SymbolsLoaded(
      owner=input.identity.owner,
      root=@common.Uri::file("/workspace"),
      query="Sy",
      items=[],
    ),
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(after.active(switched).completion is None)
}

///|
test "a remote file reply settles a truncated index menu, stale epochs do not" {
  let input = {
    ..Input::fixture(""),
    file_candidates: [@pathx.Relative("src/local.mbt")],
    file_index: FileIndexReady(epoch=3, truncated=true),
  }
  let (typing, _) = Model(input).update(
    input,
    TextChanged("open @ma"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let searching = typing.active(input)
  guard searching.completion is Some(open_menu) else {
    fail("the file token should open completion")
  }
  assert_true(open_menu.kind is Files)
  assert_true(open_menu.menu.loading())
  let root = @common.Uri::file("/workspace")
  let (stale, _) = typing.update(
    input,
    FilesLoaded(owner=input.identity.owner, root~, query="ma", epoch=2, files=[
      @pathx.Relative("src/main.mbt"),
    ]),
    Msg::test_emit(),
    Action::test_emit(),
  )
  guard stale.active(input).completion is Some(still_loading) else {
    fail("a stale epoch must not settle the menu")
  }
  assert_true(still_loading.menu.loading())
  let (settled, _) = typing.update(
    input,
    FilesLoaded(owner=input.identity.owner, root~, query="ma", epoch=3, files=[
      @pathx.Relative("src/main.mbt"),
      @pathx.Relative("docs/notes.md"),
    ]),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let entry = settled.active(input)
  guard entry.completion is Some(menu) else {
    fail("the settled menu should stay open")
  }
  assert_false(menu.menu.loading())
  inspect(menu.menu.length(), content="1")
}

///|
test "goal submission acknowledgement preserves the prompt underneath" {
  let prompt = Input::fixture("waiting prompt")
  let goal = { ..prompt, goal: { ..prompt.goal, draft: Some("old goal"), }, }
  let (edited, _) = Model(goal).update(
    goal,
    TextChanged("new goal"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let (submitted, _) = edited.update(
    goal,
    SubmitRequested,
    Msg::test_emit(),
    Action::test_emit(),
  )
  let accepted = { ..prompt, submission_sequence: 1, }
  let entry = submitted.active(accepted)
  inspect(entry.draft.task, content="waiting prompt")
  assert_true(entry.goal_draft is None)
  assert_true(entry.pending_submission is None)
}

///|
test "a mention-only draft is a submit-ready prompt" {
  let input = {
    ..Input::fixture(""),
    file_candidates: [@pathx.Relative("src/main.mbt")],
  }
  let (searching, _) = Model(input).update(
    input,
    TextChanged("@main"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let (accepted, _) = searching.update(
    input,
    CompletionAccept,
    Msg::test_emit(),
    Action::test_emit(),
  )
  let (submitted, _) = accepted.update(
    input,
    SubmitRequested,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(
    submitted.active(input).pending_submission
    is Some(PromptSubmission(sequence_before=_, _, ..)),
  )
}

///|
test "follow-up choice is per draft and resets after submission or turn completion" {
  let base = Input::fixture("follow-up")
  let input = {
    ..base,
    presentation: {
      ..base.presentation,
      primary_action: Running(
        steer_available=true,
        can_stop=true,
        submit=Steer,
        queue_available=true,
      ),
    },
  }
  let initial = Model(input)
  assert_eq(initial.active(input).submission_choice(input), Some(SteerNow))
  let (queued, _) = initial.update(
    input,
    FollowupSelected("queue"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_eq(queued.active(input).submission_choice(input), Some(QueueNext))
  let actions = queued.active(input).action_buttons(input)
  assert_eq(actions[1].title, "Queue for the next turn")
  // An unrelated render or a rejected local submission keeps the choice.
  let (sending, _) = queued.update(
    input,
    SubmitRequested,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_eq(sending.active(input).submission_choice(input), Some(QueueNext))
  let accepted = {
    ..input,
    draft: { images: [], task: "", mentions: [], },
    submission_sequence: 1,
  }
  assert_eq(
    sending.active(accepted).submission_choice(accepted),
    Some(SteerNow),
  )
  assert_eq(queued.active(base).followup_choice, None)
  let other = {
    ..input,
    identity: {
      ..input.identity,
      owner: @interop.Host({
        ..input.identity.owner.host().unwrap(),
        session: "another",
      }),
    },
  }
  assert_eq(queued.active(other).submission_choice(other), Some(SteerNow))
}

///|
test "queue default can be overridden but queue editing and steer-only hosts cannot" {
  let base = Input::fixture("follow-up")
  let input = {
    ..base,
    presentation: {
      ..base.presentation,
      primary_action: Running(
        steer_available=true,
        can_stop=true,
        submit=Queue,
        queue_available=true,
      ),
    },
  }
  let (steering, _) = Model(input).update(
    input,
    FollowupSelected("steer"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_eq(steering.active(input).submission_choice(input), Some(SteerNow))
  let editing = {
    ..input,
    presentation: {
      ..input.presentation,
      primary_action: Running(
        steer_available=true,
        can_stop=true,
        submit=SaveQueue,
        queue_available=true,
      ),
    },
  }
  let entry = steering.active(editing)
  assert_eq(entry.submission_choice(editing), None)
  assert_eq(entry.action_buttons(editing)[1].title, "Save queued message")
  let steer_only = {
    ..input,
    presentation: {
      ..input.presentation,
      primary_action: Running(
        steer_available=true,
        can_stop=true,
        submit=Steer,
        queue_available=false,
      ),
    },
  }
  let (unchanged, _) = Model(steer_only).update(
    steer_only,
    FollowupSelected("queue"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_eq(unchanged.active(steer_only).followup_choice, None)
  assert_eq(unchanged.active(steer_only).submission_choice(steer_only), None)
}

///|
test "setting a goal preserves the pending message follow-up choice" {
  let base = Input::fixture("waiting prompt")
  let input = {
    ..base,
    presentation: {
      ..base.presentation,
      primary_action: Running(
        steer_available=true,
        can_stop=true,
        submit=Steer,
        queue_available=true,
      ),
    },
  }
  let (queued, _) = Model(input).update(
    input,
    FollowupSelected("queue"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let goal = { ..input, goal: { ..input.goal, draft: Some("new goal"), }, }
  let (submitted, _) = queued.update(
    goal,
    SubmitRequested,
    Msg::test_emit(),
    Action::test_emit(),
  )
  let accepted = { ..input, submission_sequence: 1, }
  assert_eq(submitted.active(accepted).draft.task, "waiting prompt")
  assert_eq(
    submitted.active(accepted).submission_choice(accepted),
    Some(QueueNext),
  )
}

///|
test "a background successor turn resets the unsent follow-up override" {
  let base = Input::fixture("unsent draft")
  let first = {
    ..base,
    turn_id: Some("turn-1"),
    presentation: {
      ..base.presentation,
      primary_action: Running(
        steer_available=true,
        can_stop=true,
        submit=Steer,
        queue_available=true,
      ),
    },
  }
  let (queued, _) = Model(first).update(
    first,
    FollowupSelected("queue"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let (opened, _) = queued.update(
    first,
    FollowupMenuToggled,
    Msg::test_emit(),
    Action::test_emit(),
  )
  let other = {
    ..base,
    identity: {
      ..base.identity,
      owner: @interop.Host({
        ..base.identity.owner.host().unwrap(),
        session: "other",
      }),
    },
  }
  let (away, _) = opened.update(
    other,
    TextChanged("another conversation"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  // Visiting another conversation alone must not discard the selection.
  assert_eq(away.active(first).submission_choice(first), Some(QueueNext))
  // No idle presentation for turn-1 was ever delivered to this entry.
  let successor = { ..first, turn_id: Some("turn-2"), }
  let returned = away.active(successor)
  assert_eq(returned.draft.task, "unsent draft")
  assert_eq(returned.submission_choice(successor), Some(SteerNow))
  assert_false(returned.followup_menu_open)
}

///|
test "image-only drafts submit and preserve pictures until acknowledged" {
  let base = Input::fixture("")
  let input = {
    ..base,
    draft: {
      ..base.draft,
      images: [{ name: "screen.png", url: "data:image/png;base64,YQ==", }],
    },
  }
  let model = Model(base).with_entry({ ..Entry(base), draft: input.draft, })
  let (once, _) = model.update(
    base,
    SubmitRequested,
    Msg::test_emit(),
    Action::test_emit(),
  )
  let (twice, _) = model.update(
    base,
    SubmitRequested,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(once == twice)
  assert_true(
    once.active(base).pending_submission is Some(PromptSubmission(_, ..)),
  )
  assert_true(once.active(base).holds_draft())
  assert_false(once.active(base).action_buttons(input)[0].disabled)
  assert_eq(once.active(base).draft.images, input.draft.images)
  let acknowledged = { ..base, submission_sequence: 1, }
  assert_true(once.active(acknowledged).draft.images.is_empty())
}

///|
test "draft acknowledgement removes its snapshot once and retains later image reads for Local and Cloud" {
  for cloud in [false, true] {
    let base = Input::fixture("")
    let base = {
      ..base,
      presentation: { ..base.presentation, images_enabled: true, },
    }
    let input = if cloud {
      {
        ..base,
        identity: {
          owner: @interop.Cloud(account="account", session="session"),
          archive_generation: 0,
        },
      }
    } else {
      base
    }
    let image : Image = { name: "same.png", url: "data:image/png;base64,YQ==", }
    let submitted : Draft = {
      task: "sent",
      images: [image],
      mentions: [{ ref_: File(path="sent.pdf"), range: None, }],
    }
    let model = Model(input).with_entry({ ..Entry(input), draft: submitted, })
    let (sending, _) = model.update(
      input,
      SubmitRequested,
      Msg::test_emit(),
      Action::test_emit(),
    )
    let edited = sending.update(
        input,
        TextChanged("text-only next draft"),
        Msg::test_emit(),
        Action::test_emit(),
      ).0
    let text_only = edited.active({ ..input, submission_sequence: 1, }).draft
    assert_eq(text_only.task, "text-only next draft")
    assert_true(text_only.images.is_empty() && text_only.mentions.is_empty())
    let (added, _) = sending.quote_replied(
      sending.active(input),
      input,
      {
        identity: input.identity,
        content: Text(quote=None, comment=""),
        images: [image],
        send: false,
        accepted: @cmd.none,
        declined: @cmd.none,
      },
      Msg::test_emit(),
      Action::test_emit(),
    )
    assert_eq(added.active(input).draft.images.length(), 2)
    let acknowledged = { ..input, submission_sequence: 1, }
    for edit_text in [false, true] {
      let changed = if edit_text {
        added.update(
          input,
          TextChanged("next draft"),
          Msg::test_emit(),
          Action::test_emit(),
        ).0
      } else {
        added
      }
      let next = changed.active(acknowledged).draft
      assert_eq(next.task, if edit_text { "next draft" } else { "" })
      assert_true(next.mentions.is_empty())
      assert_eq(next.images, [image])
    }
    let event = @image_input.DocumentsReady([
      { name: "same.png", data_base64: "YQ==", native_path: None, },
    ])
    let (reading, _) = sending.update(
      input,
      ImageRead(
        input.identity,
        input.attachment_workspace(),
        @image_input.Reading,
      ),
      Msg::test_emit(),
      Action::test_emit(),
    )
    let retired = { ..input, entry_changes: [Retire(input.identity.owner)], }
    let (ignored, _) = reading.update(
      retired,
      ImageRead(input.identity, input.attachment_workspace(), event),
      Msg::test_emit(),
      Action::test_emit(),
    )
    assert_true(ignored.active(retired).draft.is_empty())
    assert_true(ignored.active(retired).attachment_requests.is_empty())
  }
}

///|
test "image draft reconciliation preserves local removals and additions" {
  let a : Image = { name: "a.png", url: "data:image/png;base64,YQ==", }
  let b : Image = { name: "b.png", url: "data:image/png;base64,Yg==", }
  let c : Image = { name: "c.png", url: "data:image/png;base64,Yw==", }
  let source : Draft = { task: "", mentions: [], images: [a], }
  let edited = { ..source, images: [b], }
  let incoming = { ..source, images: [a, c], }
  let merged = edited.reconciled(source~, incoming~)
  assert_eq(merged.images, [b, c])
  assert_eq(edited.images, [b])
  assert_eq(source.images, [a])
}

///|
test "removing an image is pure and affects only the selected draft" {
  let input = Input::fixture("")
  let images : Array[Image] = [
    { name: "a.png", url: "data:image/png;base64,YQ==", },
  ]
  let model = Model(input).with_entry({
    ..Entry(input),
    draft: { ..input.draft, images, },
  })
  let (once, _) = model.update(
    input,
    ImageRemoved(0),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let (twice, _) = model.update(
    input,
    ImageRemoved(0),
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(once == twice)
  assert_true(once.active(input).draft.is_empty())
  assert_eq(model.active(input).draft.images, images)
  let (invalid, _) = model.update(
    input,
    ImageRemoved(5),
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_eq(invalid.active(input).draft.images, images)
}

///|
test "image read events remain pure and settle their original cached draft" {
  let input = Input::fixture("keep text")
  let model = Model(input)
  let started = ImageRead(
    input.identity,
    input.attachment_workspace(),
    @image_input.Reading,
  )
  let (reading, _) = model.update(
    input,
    started,
    Msg::test_emit(),
    Action::test_emit(),
  )
  let (again, _) = model.update(
    input,
    started,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(reading == again)
  assert_eq(reading.active(input).image_reads, 1)
  let (blocked, _) = reading.update(
    input,
    SubmitRequested,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(blocked.active(input).pending_submission is None)
  let other = {
    ..input,
    identity: {
      ..input.identity,
      owner: @interop.Host({
        ..input.identity.owner.host().unwrap(),
        session: "other",
      }),
    },
  }
  let ready = ImageRead(
    input.identity,
    input.attachment_workspace(),
    @image_input.DocumentsReady([
      { name: "screen.png", data_base64: "YQ==", native_path: None, },
    ]),
  )
  let (settled, _) = reading.update(
    other,
    ready,
    Msg::test_emit(),
    Action::test_emit(),
  )
  let (settled_again, _) = reading.update(
    other,
    ready,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(settled == settled_again)
  assert_true(settled.active(other).attachment_requests.is_empty())
  assert_eq(settled.active(input).attachment_requests.length(), 1)
  assert_eq(settled.active(input).image_reads, 0)
  let failed = ImageRead(
    input.identity,
    input.attachment_workspace(),
    @image_input.Failed(@image_input.ReadAttachmentsFailed("read failed")),
  )
  let (failure, _) = reading.update(
    input,
    failed,
    Msg::test_emit(),
    Action::test_emit(),
  )
  let (failure_again, _) = reading.update(
    input,
    failed,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(failure == failure_again)
  assert_true(
    failure.active(input).image_error
    is Some(Image(@image_input.ReadAttachmentsFailed("read failed"))),
  )
  assert_eq(failure.active(input).image_reads, 0)
  assert_eq(failure.active(input).draft.task, "keep text")
  let retired = { ..other, entry_changes: [Retire(input.identity.owner)], }
  let (dropped, _) = reading.update(
    retired,
    ready,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(dropped.entries.all(entry => entry.owner != input.identity.owner))
}

///|
test "review context root removals reconcile beside local typing and file chips" {
  let selection : @mention_context.ReviewChanges = {
    source: {
      workspace: "/work",
      file: "main.mbt",
      original_file: None,
      base: None,
      version: "v1",
    },
    excerpts: [{ original: [], modified: [{ number: 5, text: "chosen", }], }],
  }
  let source : Draft = { task: "", mentions: [], images: [], }.with_review_changes(
    selection,
    adding=true,
  )
  let locally_edited = { ..source, task: "typed locally", }.with_mention({
    ref_: @mention_context.File(path="other.mbt"),
    range: None,
  })
  let reconciled = locally_edited.reconciled(source~, incoming={
    task: "",
    mentions: [],
    images: [],
  })
  assert_eq(reconciled.task, "typed locally")
  assert_eq(reconciled.mentions, [
    { ref_: @mention_context.File(path="other.mbt"), range: None, },
  ])
  let restored = reconciled.reconciled(
    source={ task: "", mentions: [], images: [], },
    incoming=source,
  )
  assert_eq(restored.task, "typed locally")
  assert_eq(restored.mentions.length(), 2)
  assert_true(restored.prompt().contains("chosen"))
}

///|
fn Input::shell_fixture(task : String) -> Input {
  { ..Input::fixture(task), shell: ShellAvailable, }
}

///|
test "ShellUnavailable rejects ! commands while preserving the draft for subsequent sends" {
  let input = { ..Input::fixture("!ls"), shell: ShellUnavailable, }
  let actions : Array[Action] = []
  let emit_action : @cmd.Emit[Action] = @cmd.Emit(action => {
    actions.push(action)
    @cmd.none
  })
  let advanced = {
    ..input,
    submission_sequence: input.submission_sequence + 1,
  }
  let mut state = Model(input)
  for
    msg in [
      SubmitRequested,
      NativeControl(input.identity, goal=false, SubmitRequested),
    ] {
    actions.clear()
    let (next, _) = state.update(input, msg, Msg::test_emit(), emit_action)
    assert_true(actions is [ShellCommandUnavailable(..)])
    // Concurrent submission_sequence bump must not clear the rejected `!` draft.
    assert_eq(next.active(advanced).draft.task, "!ls")
    state = next
  }
  actions.clear()
  let (edited, _) = state.update(
    advanced,
    TextChanged("hello"),
    Msg::test_emit(),
    emit_action,
  )
  let (_, _) = edited.update(
    advanced,
    SubmitRequested,
    Msg::test_emit(),
    emit_action,
  )
  assert_true(actions is [DraftSubmitted(draft={ task: "hello", .. }, ..)])
}

///|
test "a leading ! makes the draft a shell command, and deleting it undoes that" {
  let input = Input::shell_fixture("")
  let (entered, _) = Model(input).update(
    input,
    TextChanged("!"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let entry = entered.active(input)
  inspect(entry.draft.task, content="!")
  assert_true(input.shell_command(entry) is Some(""))
  // `@` is shell text here, not a file mention.
  let (typed, _) = entered.update(
    input,
    TextChanged("!ls @src"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let entry = typed.active(input)
  inspect(entry.draft.task, content="!ls @src")
  assert_true(input.shell_command(entry) is Some("ls @src"))
  assert_true(entry.completion is None)
  // The mode is the `!`: without it the text is an ordinary prompt again.
  let (left, _) = typed.update(
    input,
    TextChanged("ls @src"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(input.shell_command(left.active(input)) is None)
}

///|
test "a ! draft stays a prompt where shell commands are unavailable" {
  let input = Input::fixture("")
  let (typed, _) = Model(input).update(
    input,
    TextChanged("!ls"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let entry = typed.active(input)
  inspect(entry.draft.task, content="!ls")
  assert_true(input.shell_command(entry) is None)
}

///|
test "a shell command submits trimmed and is acknowledged like a prompt" {
  let input = Input::shell_fixture("!  echo hi  ")
  let actions : Array[Action] = []
  let (submitted, _) = Model(input).update(
    input,
    SubmitRequested,
    Msg::test_emit(),
    @cmd.Emit(action => {
      actions.push(action)
      @cmd.none
    }),
  )
  assert_true(actions is [ShellCommandSubmitted(command="echo hi", ..)])
  let accepted = {
    ..input,
    draft: { ..input.draft, task: "", },
    submission_sequence: 1,
  }
  let entry = submitted.active(accepted)
  inspect(entry.draft.task, content="")
  assert_true(entry.pending_submission is None)
}

///|
test "a blank shell command does not submit" {
  let input = Input::shell_fixture("!   ")
  let actions : Array[Action] = []
  ignore(
    Model(input).update(
      input,
      SubmitRequested,
      Msg::test_emit(),
      @cmd.Emit(action => {
        actions.push(action)
        @cmd.none
      }),
    ),
  )
  assert_true(actions is [])
}

///|
test "a shell command is accepted only where sending is" {
  let ready = Input::shell_fixture("!ls")
  let submitted = (input : Input) => {
    let actions : Array[Action] = []
    ignore(
      Model(input).update(
        input,
        SubmitRequested,
        Msg::test_emit(),
        @cmd.Emit(action => {
          actions.push(action)
          @cmd.none
        }),
      ),
    )
    actions is [ShellCommandSubmitted(..)]
  }
  let with_action = (action : PrimaryAction) => {
    ..ready,
    presentation: { ..ready.presentation, primary_action: action, },
  }
  assert_true(submitted(ready))
  assert_false(submitted(with_action(Send(available=false))))
  // A turn that is starting or being cancelled offers no send action.
  assert_false(
    submitted(
      with_action(
        Running(
          steer_available=false,
          can_stop=true,
          submit=Steer,
          queue_available=false,
        ),
      ),
    ),
  )
  assert_true(
    submitted(
      with_action(
        Running(
          steer_available=true,
          can_stop=true,
          submit=Steer,
          queue_available=false,
        ),
      ),
    ),
  )
}

///|
test "editor ownership moves preserve drafts and settle the original prompt once" {
  let input = {
    ..Input::fixture(""),
    identity: {
      owner: @interop.Cloud(account="a", session="draft:1"),
      archive_generation: 0,
    },
  }
  let model = Model(input).with_entry({
    ..Entry(input),
    draft: {
      task: "Keep this draft",
      images: [{ name: "image.png", url: "data:image/png;base64,AA==", }],
      mentions: [],
    },
    goal_draft: Some("Goal being edited"),
    attachment_sequence: 1,
    attachment_requests: [
      {
        id: 1,
        source: @protocol.AttachmentBytes(name="notes.txt", data_base64="eA=="),
        previewed: false,
        attachment_workspace: input.attachment_workspace(),
        phase: AttachmentStaged(name="notes.txt"),
      },
    ],
  })
  let owner = @interop.Cloud(account="a", session="session")
  let moved = {
    ..input,
    identity: { owner, archive_generation: 1, },
    entry_changes: [Move(from=input.identity.owner, to=owner)],
  }
  let entry = model.active(moved)
  assert_eq(entry.owner, owner)
  assert_eq(entry.draft.task, "Keep this draft")
  assert_eq(entry.draft.images.length(), 1)
  assert_eq(entry.attachment_requests.length(), 1)
  assert_eq(entry.goal_draft, Some("Goal being edited"))
  let (applied, _) = model.update(
    moved,
    EntriesChanged,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_eq(applied.entries.length(), 1)
  assert_true(applied.active(moved) == entry)
  let submitted = {
    ..entry,
    pending_submission: Some(
      PromptSubmission(sequence_before=0, entry.draft, attachments=[1]),
    ),
  }
  let pending = applied.with_entry(submitted)
  let acknowledged = { ..moved, submission_sequence: 1, }
  let settled = pending.active(acknowledged)
  assert_true(settled.draft.is_blank())
  assert_true(settled.attachment_requests.is_empty())
  let retired = {
    ..moved,
    entry_changes: [..moved.entry_changes, Retire(owner)],
  }
  assert_true(pending.active(retired).draft.is_blank())
}

///|
test "image reads follow an editor move but cannot outlive its retirement" {
  let input = {
    ..Input::fixture(""),
    workspace: None,
    identity: {
      owner: @interop.Cloud(account="a", session="draft:1"),
      archive_generation: 0,
    },
    presentation: { ..Input::fixture("").presentation, images_enabled: true, },
  }
  let (reading, _) = Model(input).update(
    input,
    ImageRead(
      input.identity,
      input.attachment_workspace(),
      @image_input.Reading,
    ),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let owner = @interop.Cloud(account="a", session="session")
  let moved = {
    ..input,
    identity: { owner, archive_generation: 1, },
    workspace: Some(Directory(@common.Uri::file("/cloud-session"))),
    entry_changes: [Move(from=input.identity.owner, to=owner)],
  }
  let reply = ImageRead(
    input.identity,
    input.attachment_workspace(),
    @image_input.DocumentsReady([
      { name: "image.png", data_base64: "AA==", native_path: None, },
    ]),
  )
  let (received, _) = reading.update(
    moved,
    reply,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_eq(received.active(moved).attachment_requests.length(), 1)
  assert_eq(received.active(moved).image_reads, 0)
  let retired = {
    ..moved,
    entry_changes: [..moved.entry_changes, Retire(owner)],
  }
  let (ignored, _) = reading.update(
    retired,
    reply,
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(ignored.active(retired).attachment_requests.is_empty())
}

///|
test "a feedback receipt from the previous account cannot settle a retry" {
  let input = Input::fixture("/feedback keep this")
  let model = Model(input)
  let sending = model.with_entry({
    ..model.active(input),
    feedback: Some(Sending("first", input.draft.task)),
  })
  let emit = Action::test_emit()
  let (reset, _) = sending.command_result(
    FeedbackAccountUpdated(signed_in=true, changed=true),
    Msg::test_emit(),
    emit,
  )
  assert_true(reset.active(input).feedback is None)
  let retry = reset.with_entry({
    ..reset.active(input),
    feedback: Some(Sending("retry", input.draft.task)),
  })
  let (late, _) = retry.command_result(
    FeedbackSettled(input.identity, "first", Ok(())),
    Msg::test_emit(),
    emit,
  )
  assert_true(late.active(input).feedback is Some(Sending("retry", _)))
  assert_eq(late.active(input).draft.task, "/feedback keep this")
}

///|
test "expiring an inline notice clears only its matching submitted feedback notice" {
  let input = Input::fixture("")
  let model = Model(input)
  let sending = model.with_entry({
    ..Entry(input),
    feedback: Some(Sending("new", "/feedback again")),
  })
  assert_true(
    attachment_step(sending, input, NoticeExpired("new")).active(input).feedback ==
    Some(Sending("new", "/feedback again")),
  )
  let submitted = model.with_entry({
    ..Entry(input),
    feedback: Some(Submitted("new")),
  })
  assert_true(
    attachment_step(submitted, input, NoticeExpired("old")).active(input).feedback ==
    Some(Submitted("new")),
  )
  assert_true(
    attachment_step(submitted, input, NoticeExpired("new")).active(input).feedback
    is None,
  )
}

///|
test "MoonBit 365 privacy notice renders across locales and scopes its actions to the composer identity" {
  let input = Input::fixture("")
  let locales : Array[@i18n.Locale] = [
    English,
    Spanish,
    SimplifiedChinese,
    TraditionalChinese,
    Japanese,
  ]
  for locale in locales {
    assert_true(
      MoonBit365PrivacyNotice.render(
        locale~,
        holds_draft=false,
        input.identity,
        Action::test_emit(),
      )
      is Some(_),
    )
    assert_false(ui(locale, MoonBit365PrivacyNoticeText).is_blank())
    assert_false(ui(locale, SwitchProviderLabel).is_blank())
    assert_false(ui(locale, GotItLabel).is_blank())
  }
  assert_eq(
    MoonBit365PrivacySettingsRequested(identity=input.identity).identity(),
    input.identity,
  )
  assert_eq(
    MoonBit365PrivacyDismissed(identity=input.identity).identity(),
    input.identity,
  )
}

///|
test "disabled composer ignores typing, history recall, and completion acceptance" {
  let base = {
    ..Input::fixture("keep me"),
    history: ["earlier prompt"],
    file_candidates: [@pathx.Relative("src/main.mbt")],
  }
  let (with_menu, _) = Model(base).update(
    base,
    TextChanged("keep @main"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(with_menu.active(base).completion is Some(_))
  let disabled = {
    ..base,
    presentation: { ..base.presentation, disabled: true, },
  }
  for
    msg in [
      TextChanged("overwrite"),
      HistoryMoved(-1),
      CompletionAccept,
      CompletionPick(0),
    ] {
    let (next, _) = with_menu.update(
      disabled,
      msg,
      Msg::test_emit(),
      Action::test_emit(),
    )
    assert_eq(next.active(disabled).draft.task, "keep @main")
    let (again, _) = next.update(
      disabled,
      msg,
      Msg::test_emit(),
      Action::test_emit(),
    )
    assert_true(next == again)
  }
  let goal_disabled = {
    ..disabled,
    goal: { standing: None, pending: None, draft: Some("Keep goal"), },
  }
  let goal_actions = Model(goal_disabled)
    .active(goal_disabled)
    .action_buttons(goal_disabled)
  assert_eq(goal_actions.length(), 1)
  assert_true(goal_actions[0].intent is SetGoal)
  assert_true(goal_actions[0].disabled)
}

///|
test "composer detaches in-flight submitted draft preserves duplicate follow-up typing and merges unacknowledged failure" {
  let source = @protocol.AttachmentBytes(
    name="report.pdf",
    data_base64="JVBERg==",
  )
  let base = {
    ..Input::fixture(""),
    identity: {
      owner: @interop.Cloud(account="user", session="session"),
      archive_generation: 0,
    },
    staged_attachments: [source],
    presentation: { ..Input::fixture("").presentation, images_enabled: true, },
  }
  let image : Image = { name: "shot.png", url: "data:image/png;base64,YQ==", }
  let mention : Mention = { ref_: File(path="src/main.mbt"), range: None, }
  let sent_draft : Draft = {
    task: "Send me now",
    images: [image],
    mentions: [mention],
  }
  let model = Model(base).with_entry({ ..Entry(base), draft: sent_draft, })
  let (submitted, _) = model.update(
    base,
    SubmitRequested,
    Msg::test_emit(),
    Action::test_emit(),
  )
  let in_flight = {
    ..base,
    detach_pending_submission: true,
    presentation: {
      ..base.presentation,
      primary_action: Send(available=false),
    },
  }
  let active_in_flight = submitted.active(in_flight)
  assert_true(active_in_flight.draft.is_empty())
  assert_true(active_in_flight.attachment_requests.is_empty())
  assert_true(
    active_in_flight.mention_chips(Msg::test_emit(), disabled=false).is_empty(),
  )
  assert_true(
    active_in_flight.draft
    .image_previews(Msg::test_emit(), disabled=false)
    .is_empty(),
  )
  let send_buttons = active_in_flight.action_buttons(in_flight)
  assert_eq(send_buttons.length(), 1)
  assert_true(send_buttons[0].disabled)
  let running_in_flight = {
    ..in_flight,
    presentation: {
      ..in_flight.presentation,
      primary_action: Running(
        steer_available=false,
        can_stop=true,
        submit=Steer,
        queue_available=false,
      ),
    },
  }
  let running_buttons = submitted
    .active(running_in_flight)
    .action_buttons(running_in_flight)
  assert_eq(running_buttons.length(), 1)
  assert_eq(running_buttons[0].dom_id(), "stop")

  // Typing the exact same text while the first submission is in flight must
  // survive acknowledgement instead of being subtracted as already sent.
  let (retyped_same, _) = submitted.update(
    running_in_flight,
    TextChanged("Send me now"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let acknowledged = {
    ..running_in_flight,
    staged_attachments: [],
    submission_sequence: 1,
    detach_pending_submission: false,
  }
  assert_eq(retyped_same.active(acknowledged).draft.task, "Send me now")

  // If transport fails uncertainly before advancing `submission_sequence`, the
  // detached submission and its staged attachments merge ahead of newer local
  // typing while keeping Send unlocked and late server acknowledgement intact.
  let (typed_followup, _) = submitted.update(
    running_in_flight,
    TextChanged("Follow-up thought"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  let (after_uncertain_failure, _) = typed_followup.update(
    base,
    EntriesChanged,
    Msg::test_emit(),
    Action::test_emit(),
  )
  let restored = after_uncertain_failure.active(base)
  assert_eq(restored.draft.task, "Send me now\n\nFollow-up thought")
  assert_eq(restored.draft.mentions, [mention])
  assert_eq(restored.draft.images, [image])
  assert_eq(restored.attachment_requests.length(), 1)
  assert_false(restored.action_buttons(base)[0].disabled)
  assert_eq(
    restored.mention_chips(Msg::test_emit(), disabled=false).length(),
    2,
  )
  assert_eq(
    restored.draft.image_previews(Msg::test_emit(), disabled=false).length(),
    1,
  )
  let late_ack = { ..base, staged_attachments: [], submission_sequence: 1, }
  let settled_after_late_ack = after_uncertain_failure.active(late_ack)
  assert_eq(settled_after_late_ack.draft.task, "Follow-up thought")
  assert_true(settled_after_late_ack.draft.mentions.is_empty())
  assert_true(settled_after_late_ack.draft.images.is_empty())
  assert_true(settled_after_late_ack.attachment_requests.is_empty())
}
