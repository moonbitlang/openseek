///|
/// The OpenSeek composer's approval mode menu, read off the root's
/// projection.
fn approval_select(model : Model) -> @composer.ApprovalSelect? {
  for status in model.composer_input().presentation.status {
    if status is ApprovalStatus(select) {
      return Some(select)
    }
  }
  None
}

///|
fn approval_action(model : Model, action : @composer.Action) -> Model {
  let (_, next) = update(test_dispatch(), ComposerAction(action), model)
  next
}

///|
fn choose_approval(model : Model, mode : @protocol.OpenSeekApproval) -> Model {
  let identity = model.composer_input().identity
  let opened = approval_action(model, ApprovalMenuToggled(identity~))
  approval_action(opened, ApprovalSelected(identity~, mode~))
}

///|
test "an OpenSeek conversation is auto-reviewed until it asks" {
  let model = test_model()
  assert_true(
    approval_select(model)
    is Some({ mode: ApprovalReview, open: false, enabled: true, }),
  )
  let conv = model.active()
  assert_true(
    model.approval_for(conv.device, conv.session_id) is ApprovalReview,
  )
}

///|
test "the approval menu opens and closes from the composer" {
  let model = test_model()
  let identity = model.composer_input().identity
  let opened = approval_action(model, ApprovalMenuToggled(identity~))
  assert_true(approval_select(opened) is Some({ open: true, .. }))
  let dismissed = approval_action(opened, SelectMenuDismissed(identity~))
  assert_true(approval_select(dismissed) is Some({ open: false, .. }))
}

///|
test "asking is remembered for that conversation only" {
  let model = test_model()
  let conv = model.active()
  let asking = choose_approval(model, ApprovalAsk)
  assert_true(
    approval_select(asking)
    is Some({ mode: ApprovalAsk, open: false, enabled: true, }),
  )
  assert_true(asking.approval_for(conv.device, conv.session_id) is ApprovalAsk)
  // Another conversation is untouched: asking is never inherited.
  assert_true(
    asking.approval_for(conv.device, "another-session") is ApprovalReview,
  )
  // Choosing auto-review again forgets it.
  let reviewed = choose_approval(asking, ApprovalReview)
  assert_true(approval_select(reviewed) is Some({ mode: ApprovalReview, .. }))
  assert_true(reviewed.conversation_approval_modes.is_empty())
}

///|
test "legacy YOLO and Ask choices are read and written with canonical names" {
  let rows = parse_conversation_approvals(
    "[\"local/old\", [\"local/new\", \"yolo\"]]",
  )
  let model = { ..test_model(), conversation_approval_modes: rows, }
  assert_true(model.approval_for(Local, "old") is ApprovalAsk)
  assert_true(model.approval_for(Local, "new") is ApprovalAlways)
  assert_true(model.approval_for(Local, "other") is ApprovalReview)
  assert_eq(rows[1].1.wire(), "always")
  assert_true(parse_conversation_approvals(Json(rows).stringify()) == rows)
}

///|
test "the asking list keeps the newest choices within the cap" {
  let keys : Array[String] = [
    for index in 0..<(ConversationApprovalsLimit + 5) => "local/s\{index}"
  ]
  let folded = keys.fold(init=[], (acc, key) => {
    approvals_with(acc, key, ApprovalAsk)
  })
  assert_eq(folded.length(), ConversationApprovalsLimit)
  assert_eq(folded[0].0, "local/s\{ConversationApprovalsLimit + 4}")
  assert_true(parse_conversation_approvals(Json(folded).stringify()) == folded)
  assert_true(parse_conversation_approvals("not json").is_empty())
}

///|
/// A running turn keeps the policy its engine started with, so the menu is
/// locked until the turn ends rather than showing a mode not in effect.
test "the approval mode is locked while a turn runs" {
  let model = test_model().replace_conversation(running_conversation())
  assert_true(
    approval_select(model)
    is Some({ mode: ApprovalReview, open: false, enabled: false, }),
  )
  let conv = model.active()
  let identity = model.composer_input().identity
  let toggled = approval_action(model, ApprovalMenuToggled(identity~))
  assert_true(toggled.select_menu is None)
  let chosen = approval_action(
    model,
    ApprovalSelected(identity~, mode=ApprovalAsk),
  )
  assert_true(
    chosen.approval_for(conv.device, conv.session_id) is ApprovalReview,
  )
}

///|
/// A turn started in the conversation on screen, even by another client,
/// locks the approval mode, so its open menu closes rather than lingering.
test "a started turn closes the open approval menu" {
  let model = test_model()
  let identity = model.composer_input().identity
  let opened = approval_action(model, ApprovalMenuToggled(identity~))
  assert_true(opened.select_menu is Some(OpenSeekApprovalMenu))
  let running = opened.replace_conversation(running_conversation())
  assert_true(running.select_menu is None)
  assert_true(approval_select(running) is Some({ open: false, .. }))
  // Another menu stays open.
  let model_menu = { ..model, select_menu: Some(OpenSeekModelMenu), }
  assert_true(
    model_menu.replace_conversation(running_conversation()).select_menu
    is Some(OpenSeekModelMenu),
  )
}
