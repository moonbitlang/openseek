///|
fn Entry::panel(self : Entry, input : Input) -> @mobile_shell.Form[Msg] {
  self
  .native_controls(input, self.editor_controls(English, input), English)
  .form()
}

///|
test "model picks use the committed draft and stop accepting transfers during an attachment read" {
  let input = Input::fixture("before")
  let picker : ModelSelect = {
    id: "models",
    selected: "one",
    open: false,
    disabled: false,
    title: "Model",
    groups: [
      {
        label: "Provider",
        options: [
          { value: "one", label: "One", },
          { value: "two", label: "Two", },
        ],
      },
    ],
  }
  let input = {
    ..input,
    presentation: { ..input.presentation, status: [ModelStatus(picker)], },
  }
  let entry = Entry(input)
  guard entry.panel(input).resolve("model:two", None) is Some(msg) else {
    fail("missing enabled model")
  }
  let draft = { ..entry.draft, task: "刚提交的文本", }
  let changed = { ..entry, draft, }
  let sent = []
  ignore(
    Model(input)
    .with_entry(changed)
    .update(input, msg, Msg::test_emit(), action => {
      sent.push(action)
      @cmd.none
    }),
  )
  assert_true(
    sent is [ModelSelected(value="two", identity~, draft=selected)] &&
    identity == input.identity &&
    selected == draft,
  )
  let reading = { ..changed, image_reads: 1, }
  assert_true(reading.panel(input).resolve("model:two", None) is None)
}

///|
test "a committed draft removes the native continuation offer but keeps an unanswered question" {
  let input = Input::fixture("")
  let input = {
    ..input,
    presentation: {
      ..input.presentation,
      context: [
        ContextYieldNotice(continue_available=true),
        ApprovalRequest({
          id: "q",
          tool_name: "write",
          detail: "report",
          target_label: None,
          body: Some("line one\nline two"),
          answered: false,
        }),
      ],
    },
  }
  let entry = Entry(input)
  assert_true(entry.panel(input).resolve("continue", None) is Some(_))
  let changed = {
    ..entry,
    draft: { ..entry.draft, task: "don't replace me", },
  }
  let form = changed.panel(input)
  assert_true(form.resolve("continue", None) is None)
  guard form.resolve("deny", None) is Some(NativeAction(answer)) else {
    fail("missing decision")
  }
  assert_true(
    answer(changed.draft) is ApprovalAnswered(id="q", allow=false, ..),
  )
}

///|
test "native file confirmation stages the original document and the tray can remove it" {
  let input = {
    ..Input::fixture(""),
    identity: {
      owner: @interop.Cloud(account="user", session="draft:1"),
      archive_generation: 0,
    },
    workspace: None,
    root: None,
    cloud_access: Some({ token: "fixture", epoch: 1, }),
  }
  let source = @protocol.AttachmentBytes(
    name="report.pdf",
    data_base64="JVBERg==",
  )
  let (entry, _) = Entry(input).prepare_attachments([source], Msg::test_emit())
  let key = "attachment:\{entry.attachment_requests[0].id}"
  let form = entry.panel(input)
  assert_false(ToJson::to_json(form.items).stringify().contains("JVBERg=="))
  guard form.resolve(key + ":upload", None) is Some(upload) else {
    fail("missing upload action")
  }
  let model = attachment_step(Model(input).with_entry(entry), input, upload)
  let staged = model.active(input)
  assert_true(staged.can_send(input))
  assert_true(staged.attachment_requests[0].source == source)
  guard staged.panel(input).resolve(key + ":remove", None) is Some(remove) else {
    fail("missing remove action")
  }
  assert_true(
    attachment_step(model, input, remove).active(input).attachment_requests.is_empty(),
  )
}
