///|
fn attachment_step(model : Model, input : Input, message : Msg) -> Model {
  model.update(input, message, Msg::test_emit(), Action::test_emit()).0
}

///|
fn attachment_reading(input : Input) -> Model {
  attachment_step(
    Model(input),
    input,
    ImageRead(
      input.identity,
      input.attachment_workspace(),
      @image_input.NativePicked(Ok(Some("/Downloads/report.pdf"))),
    ),
  )
}

///|
test "native picker results preserve concurrent browser reads and remain pure" {
  let input = Input::fixture("keep this text")
  for reads in [0, 1] {
    let model = Model(input).with_entry({ ..Entry(input), image_reads: reads, })
    for
      result in [
        Ok(None),
        Ok(Some("/Downloads/report.pdf")),
        Err(@image_input.Bridge(@interop.External("picker failed"))),
      ] {
      let msg = ImageRead(
        input.identity,
        input.attachment_workspace(),
        @image_input.NativePicked(result),
      )
      let next = attachment_step(model, input, msg)
      assert_true(next == attachment_step(model, input, msg))
      assert_eq(next.active(input).image_reads, reads)
      assert_eq(next.active(input).draft, input.draft)
      match result {
        Ok(None) => assert_true(next == model)
        Ok(Some(_)) => {
          assert_eq(next.active(input).attachment_requests.length(), 1)
          assert_true(
            next.active(input).attachment_requests[0].phase
            is AttachmentPreparing,
          )
          assert_false(next.active(input).can_send(input))
        }
        Err(_) => {
          assert_true(
            next.active(input).image_error
            is Some(
              Image(@image_input.Bridge(@interop.External("picker failed"))),
            ),
          )
          assert_true(next.active(input).attachment_requests.is_empty())
        }
      }
      assert_eq(model.active(input).image_reads, reads)
      assert_true(model.active(input).attachment_requests.is_empty())
    }
  }
}

///|
test "native selection belongs to its original draft and ignores retired drafts" {
  let input = Input::fixture("keep this text")
  let other = {
    ..input,
    identity: {
      ..input.identity,
      owner: @interop.Host({ channel: Local, session: "other", }),
    },
  }
  let msg = ImageRead(
    input.identity,
    input.attachment_workspace(),
    @image_input.NativePicked(Ok(Some("/Downloads/report.pdf"))),
  )
  let model = Model(input)
  let next = attachment_step(model, other, msg)
  assert_eq(next.active(input).attachment_requests.length(), 1)
  assert_true(next.active(other).attachment_requests.is_empty())
  let retired = { ..other, entry_changes: [Retire(input.identity.owner)], }
  let dropped = attachment_step(model, retired, msg)
  assert_true(dropped.entries.all(entry => entry.owner != input.identity.owner))
  let changed = {
    ..input,
    workspace: Some(Directory(@common.Uri::file("/other"))),
  }
  assert_true(
    attachment_step(model, changed, msg).active(changed).attachment_requests.is_empty(),
  )
}

///|
test "native preparation blocks send and removing a staged file preserves the draft" {
  let input = Input::fixture("keep this text")
  let model = attachment_reading(input)
  let request = model.active(input).attachment_requests[0]
  assert_eq(model.active(input).draft.task, "keep this text")
  assert_true(model.active(input).draft.mentions.is_empty())
  assert_false(model.active(input).can_send(input))
  assert_true(model.active(input).action_buttons(input)[0].disabled)
  let waiting = attachment_step(
    model,
    input,
    AttachmentPrepared(
      input.identity,
      request.attachment_workspace,
      request.id,
      Ok(@protocol.AttachmentUploadRequired(name="report.pdf")),
    ),
  )
  assert_true(waiting.active(input).can_send(input))
  assert_false(waiting.active(input).action_buttons(input)[0].disabled)
  let cancelled = attachment_step(
    waiting,
    input,
    AttachmentCancelled(
      input.identity,
      request.attachment_workspace,
      request.id,
    ),
  )
  assert_eq(cancelled.active(input).draft, input.draft)
  assert_true(cancelled.active(input).can_send(input))
  assert_true(cancelled.active(input).attachment_requests.is_empty())
  assert_false(cancelled.active(input).action_buttons(input)[0].disabled)
}

///|
test "pending document attachments disable steering while Stop remains available" {
  let base = Input::fixture("steer after attaching the document")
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
  let model = attachment_reading(input)
  let request = model.active(input).attachment_requests[0]
  let actions = model.active(input).action_buttons(input)
  assert_eq(actions.map(action => action.dom_id()), ["stop", "send"])
  assert_false(actions[0].disabled)
  assert_true(actions[1].disabled)
  let waiting = attachment_step(
    model,
    input,
    AttachmentPrepared(
      input.identity,
      request.attachment_workspace,
      request.id,
      Ok(@protocol.AttachmentUploadRequired(name="report.pdf")),
    ),
  )
  let cancelled = attachment_step(
    waiting,
    input,
    AttachmentCancelled(
      input.identity,
      request.attachment_workspace,
      request.id,
    ),
  )
  assert_false(cancelled.active(input).action_buttons(input)[1].disabled)
}

///|
test "workspace documents reuse clickable file mentions and retain existing images" {
  let input = {
    ..Input::fixture("inspect"),
    draft: {
      ..Input::fixture("inspect").draft,
      images: [{ name: "old.png", url: "data:image/png;base64,YQ==", }],
    },
  }
  let model = attachment_reading(input)
  let request = model.active(input).attachment_requests[0]
  let ready = attachment_step(
    model,
    input,
    AttachmentPrepared(
      input.identity,
      request.attachment_workspace,
      request.id,
      Ok(@protocol.WorkspaceAttachment(path="docs/report.pdf")),
    ),
  )
  let draft = ready.active(input).draft
  assert_eq(draft.images, input.draft.images)
  assert_true(draft.prompt().contains("<file path=\"docs/report.pdf\"/>"))
  assert_eq(
    @mention_context.target(draft.mentions[0].ref_).map(target => target.file),
    Some("docs/report.pdf"),
  )
  assert_true(ready.active(input).can_send(input))
}

///|
test "import results follow the original host draft and cannot cross workspaces" {
  let base = Input::fixture("original")
  let input = {
    ..base,
    staged_attachments: [@protocol.AttachmentPath("/Downloads/report.pdf")],
  }
  let sending = attachment_step(Model(input), input, SubmitRequested)
  assert_false(sending.active(input).can_send(input))
  let changed = {
    ..input,
    workspace: Some(Directory(@common.Uri::file("/other"))),
  }
  let actions : Array[Action] = []
  let reply = AttachmentsImported(
    identity=input.identity,
    workspace=input.attachment_workspace().unwrap(),
    sequence=input.submission_sequence,
    first=1,
    draft=input.draft,
    choice=None,
    paths=[(1, "report.pdf")],
    failure=None,
  )
  let (stale, _) = sending.update(changed, reply, Msg::test_emit(), action => {
    actions.push(action)
    @cmd.none
  })
  assert_true(actions.is_empty())
  assert_true(stale.active(changed).draft.mentions.is_empty())
  let (done, _) = sending.update(input, reply, Msg::test_emit(), action => {
    actions.push(action)
    @cmd.none
  })
  assert_true(
    actions
    is [
      DraftSubmitted(
        draft={ mentions: [{ ref_: File(path="report.pdf"), .. }], .. },
        ..
      ),
    ],
  )
  assert_true(attachment_step(done, input, reply) == done)
  let other = {
    ..base,
    identity: {
      ..base.identity,
      owner: Host({ channel: Local, session: "another", }),
    },
    submission_sequence: input.submission_sequence + 5,
  }
  let background = attachment_step(sending, other, reply)
  assert_eq(background.active(other).draft, other.draft)
  let acknowledged = {
    ..input,
    staged_attachments: [],
    draft: { ..input.draft, task: "", },
    submission_sequence: input.submission_sequence + 1,
  }
  assert_true(background.active(acknowledged).draft.is_empty())
}

///|
test "remote document selections stage bytes instead of sending client paths" {
  let input = {
    ..Input::fixture("inspect"),
    identity: {
      owner: @interop.Host({
        channel: @interop.Remote("device"),
        session: "remote",
      }),
      archive_generation: 0,
    },
  }
  let reading = attachment_step(
    Model(input),
    input,
    ImageRead(
      input.identity,
      input.attachment_workspace(),
      @image_input.Reading,
    ),
  )
  let prepared = attachment_step(
    reading,
    input,
    ImageRead(
      input.identity,
      input.attachment_workspace(),
      @image_input.DocumentsReady([
        {
          name: "notes.md",
          data_base64: "IyBOb3Rlcw==",
          native_path: Some("/workspace/notes.md"),
        },
      ]),
    ),
  )
  assert_true(
    prepared.active(input).attachment_requests[0].source
    is @protocol.AttachmentBytes(name="notes.md", data_base64="IyBOb3Rlcw=="),
  )
  assert_true(
    prepared.active(input).attachment_requests[0].phase
    is AttachmentStaged(name="notes.md"),
  )
}

///|
test "blank Cloud stages bytes locally and submits them without a workspace or file path" {
  let input = {
    ..Input::fixture(""),
    identity: {
      owner: @interop.Cloud(account="user", session="draft:1"),
      archive_generation: 0,
    },
    workspace: None,
    cloud_access: Some({ token: "fixture", epoch: 1, }),
  }
  let reading = attachment_step(
    Model(input),
    input,
    ImageRead(input.identity, None, @image_input.Reading),
  )
  let chosen = attachment_step(
    reading,
    input,
    ImageRead(
      input.identity,
      None,
      @image_input.DocumentsReady([
        {
          name: "report.pdf",
          data_base64: "JVBERg==",
          native_path: Some("/private/browser/report.pdf"),
        },
      ]),
    ),
  )
  let request = chosen.active(input).attachment_requests[0]
  assert_true(
    request.source is AttachmentBytes(name="report.pdf", data_base64="JVBERg=="),
  )
  assert_true(chosen.active(input).can_send(input))
  let available = {
    ..input,
    workspace: Some(Directory(@common.Uri::file("/cloud-session"))),
  }
  let restored = chosen.active(available)
  assert_true(restored.attachment_requests == [request])
  assert_true(restored.reconciled(input).attachment_requests == [request])
  assert_true(
    chosen.active(input).attachment_requests[0].phase
    is AttachmentStaged(name="report.pdf"),
  )
  let actions : Array[Action] = []
  ignore(
    chosen.update(input, SubmitRequested, Msg::test_emit(), action => {
      actions.push(action)
      @cmd.none
    }),
  )
  assert_true(
    actions
    is [
      DraftAttachmentsSubmitted(
        draft={ task: "", .. },
        attachments=[AttachmentBytes(name="report.pdf", data_base64="JVBERg==")],
        ..
      ),
    ],
  )
  let removed = attachment_step(
    chosen,
    input,
    AttachmentCancelled(input.identity, None, request.id),
  )
  assert_true(removed.active(input).attachment_requests.is_empty())
}

///|
test "removing a same-named attachment keeps only the other PDF quotation and resolves it on Cloud send" {
  let first = @protocol.AttachmentBytes(name="notes.pdf", data_base64="YQ==")
  let second = @protocol.AttachmentBytes(name="notes.pdf", data_base64="Yg==")
  let input = {
    ..Input::fixture(""),
    identity: {
      owner: Cloud(account="user", session="live"),
      archive_generation: 0,
    },
    staged_attachments: [first, second],
  }
  let mut draft = input.draft
  for id in [1, 2] {
    let quote : Json = {
      "schema": "office.selection.materialized.v1",
      "selection": { "text": "selected" },
      "source": { "reference": { "file": Json(preview_path(id, "notes.pdf")) } },
      "comment": Json("quote-\{id}"),
    }
    draft = draft.with_office_selection(Some(quote.stringify()))
  }
  let input = { ..input, draft, }
  let removed = attachment_step(
    Model(input),
    input,
    AttachmentCancelled(input.identity, input.attachment_workspace(), 1),
  )
  let entry = removed.active(input)
  assert_eq(entry.draft.mentions.length(), 1)
  let sent = entry.draft
    .cloud_previews(entry.attachment_requests)
    .with_imported_attachment(1, second, "docs/notes.pdf")
  assert_true(sent.prompt().contains("quote-2"))
  assert_false(sent.prompt().contains("quote-1"))
  assert_false(sent.prompt().contains(".openseek/drafts"))
  assert_true(sent.prompt().contains("docs/notes.pdf"))
}

///|
test "running follow-ups submit staged attachments with mixed or attachment-only drafts" {
  let base = Input::fixture("")
  let source = @protocol.AttachmentBytes(
    name="report.pdf",
    data_base64="JVBERg==",
  )
  let mixed : Draft = {
    task: "inspect this report",
    images: [{ name: "chart.png", url: "data:image/png;base64,YQ==", }],
    mentions: [{ ref_: File(path="notes.txt"), range: None, }],
  }
  for submit in [Steer, Queue] {
    for draft in [base.draft, mixed] {
      let input = {
        ..base,
        identity: {
          owner: @interop.Cloud(account="user", session="session"),
          archive_generation: 0,
        },
        draft,
        staged_attachments: [source],
        presentation: {
          ..base.presentation,
          primary_action: Running(
            steer_available=true,
            can_stop=true,
            submit~,
            queue_available=true,
          ),
        },
      }
      let model = Model(input)
      let buttons = model.active(input).action_buttons(input)
      assert_eq(buttons.length(), 2)
      assert_false(buttons[1].disabled)
      let entry = model.active(input)
      for
        blocked_entry in [
          entry.with_attachment_phase(1, AttachmentPreparing),
          entry.with_attachment_phase(1, AttachmentImporting),
        ] {
        let unready = model.with_entry(blocked_entry)
        assert_true(unready.active(input).action_buttons(input)[1].disabled)
        let blocked : Array[Action] = []
        ignore(
          unready.update(input, SubmitRequested, Msg::test_emit(), action => {
            blocked.push(action)
            @cmd.none
          }),
        )
        assert_true(blocked.is_empty())
      }
      let actions : Array[Action] = []
      let (submitted, _) = model.update(
        input,
        SubmitRequested,
        Msg::test_emit(),
        action => {
          actions.push(action)
          @cmd.none
        },
      )
      guard actions
        is [FollowupSubmitted(identity~, draft=sent, choice~, attachments~)] else {
        fail("expected the existing follow-up action with staged sources")
      }
      assert_eq(identity, input.identity)
      assert_eq(sent, draft)
      assert_eq(choice, if submit is Steer { SteerNow } else { QueueNext })
      assert_eq(attachments, [source])
      assert_eq(submitted.active(input).draft, draft)
      assert_eq(submitted.active(input).attachment_requests.length(), 1)
      let acknowledged = {
        ..input,
        draft: base.draft,
        staged_attachments: [],
        submission_sequence: 1,
      }
      assert_true(submitted.active(acknowledged).draft.is_blank())
      assert_true(submitted.active(acknowledged).attachment_requests.is_empty())
    }
  }
}

///|
test "running follow-up acknowledgement preserves newer draft text images and references" {
  for submit in [Steer, Queue] {
    let base = Input::fixture("submitted text")
    let image : Image = { name: "sent.png", url: "data:image/png;base64,YQ==", }
    let input = {
      ..base,
      identity: {
        owner: @interop.Cloud(account="user", session="session"),
        archive_generation: 0,
      },
      draft: {
        ..base.draft,
        images: [image],
        mentions: [{ ref_: File(path="sent.txt"), range: None, }],
      },
      staged_attachments: [
        @protocol.AttachmentBytes(name="report.pdf", data_base64="JVBERg=="),
      ],
      presentation: {
        ..base.presentation,
        primary_action: Running(
          steer_available=true,
          can_stop=true,
          submit~,
          queue_available=true,
        ),
      },
    }
    let submitted = attachment_step(Model(input), input, SubmitRequested)
    let edited = attachment_step(submitted, input, TextChanged("next draft"))
    let next_file : @image_input.Document = {
      name: "next.md",
      data_base64: "bmV4dA==",
      native_path: None,
    }
    let edited = attachment_step(
      edited,
      input,
      ImageRead(
        input.identity,
        input.attachment_workspace(),
        @image_input.Reading,
      ),
    )
    let edited = attachment_step(
      edited,
      input,
      ImageRead(
        input.identity,
        input.attachment_workspace(),
        @image_input.DocumentsReady([next_file]),
      ),
    )
    let next_reference : Mention = { ref_: File(path="next.txt"), range: None, }
    let acknowledged = {
      ..input,
      draft: { task: "", images: [], mentions: [next_reference], },
      staged_attachments: [],
      submission_sequence: 1,
    }
    let entry = edited.active(acknowledged)
    assert_eq(entry.draft.task, "next draft")
    assert_true(entry.draft.images.is_empty())
    assert_eq(entry.draft.mentions, [next_reference])
    assert_eq(entry.attachment_requests.length(), 1)
    assert_true(
      entry.attachment_requests[0].phase is AttachmentStaged(name="next.md"),
    )
    assert_true(entry.pending_submission is None)
  }
}

///|
test "running follow-ups without staged attachments retain their existing input" {
  let base = Input::fixture("follow-up")
  for submit in [Steer, Queue] {
    for
      draft in [
        base.draft,
        {
          ..base.draft,
          task: "",
          images: [{ name: "chart.png", url: "data:image/png;base64,YQ==", }],
        },
        {
          ..base.draft,
          task: "",
          mentions: [{ ref_: File(path="notes.txt"), range: None, }],
        },
      ] {
      let input = {
        ..base,
        draft,
        presentation: {
          ..base.presentation,
          primary_action: Running(
            steer_available=true,
            can_stop=true,
            submit~,
            queue_available=true,
          ),
        },
      }
      let actions : Array[Action] = []
      ignore(
        Model(input).update(input, SubmitRequested, Msg::test_emit(), action => {
          actions.push(action)
          @cmd.none
        }),
      )
      assert_true(
        actions is [FollowupSubmitted(draft=sent, attachments=[], ..)] &&
        sent == draft,
      )
    }
  }
}

///|
test "Host follow-ups import files before steering" {
  let base = Input::fixture("keep this draft")
  let input = {
    ..base,
    staged_attachments: [
      @protocol.AttachmentBytes(name="report.pdf", data_base64="JVBERg=="),
    ],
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
  let model = Model(input)
  assert_true(model.active(input).can_send(input))
  assert_false(model.active(input).action_buttons(input)[1].disabled)
  let actions : Array[Action] = []
  ignore(
    model.update(input, SubmitRequested, Msg::test_emit(), action => {
      actions.push(action)
      @cmd.none
    }),
  )
  assert_true(actions.is_empty())
  assert_eq(model.active(input).draft, base.draft)
}

///|
test "idle queue editing reuses draft submission without Stop or follow-up controls" {
  let base = Input::fixture("Edited queue")
  let input = {
    ..base,
    presentation: {
      ..base.presentation,
      primary_action: SaveQueuedInput(available=true),
    },
  }
  let model = Model(input)
  let buttons = model.active(input).action_buttons(input)
  assert_eq(buttons.length(), 1)
  assert_eq(buttons[0].dom_id(), "send")
  assert_false(buttons[0].disabled)
  let actions : Array[Action] = []
  let (submitted, _) = model.update(input, SubmitRequested, Msg::test_emit(), action => {
    actions.push(action)
    @cmd.none
  })
  assert_true(
    actions is [DraftSubmitted(draft={ task: "Edited queue", .. }, ..)],
  )
  let edited = attachment_step(submitted, input, TextChanged("Next draft"))
  let acknowledged = {
    ..input,
    draft: { task: "", images: [], mentions: [], },
    submission_sequence: 1,
  }
  assert_eq(edited.active(acknowledged).draft.task, "Next draft")
}

///|
test "attachment refusals and raw local bridge errors render localized copy" {
  let input = Input::fixture("keep this text")
  let model = attachment_reading(input)
  let request = model.active(input).attachment_requests[0]
  let refused = attachment_step(
    model,
    input,
    AttachmentPrepared(
      input.identity,
      request.attachment_workspace,
      request.id,
      Ok(@protocol.AttachmentRefused(FileTooLarge)),
    ),
  )
  assert_true(refused.active(input).attachment_requests.is_empty())
  guard refused.active(input).image_error is Some(failure) else {
    fail("expected attachment failure")
  }
  assert_true(failure is Refused(FileTooLarge))
  assert_eq(failure.text(English), "Attachments must be 20 MiB or smaller")
  assert_eq(failure.text(SimplifiedChinese), "附件大小不能超过 20 MiB")
  let bridge_fallback = AttachmentFailure::Bridge(
    @interop.External("op ext:openseek/fs.import_attachment failed"),
  )
  assert_eq(
    bridge_fallback.text(English),
    "Could not attach file. Please try again",
  )
  assert_eq(
    bridge_fallback.text(SimplifiedChinese),
    "添加附件失败，请重试",
  )
}

///|
test "independent drafts accept pasted attachments and preserve remaining uploads across folder allocation" {
  let store_uri = @common.Uri::file("/host/conversation/workspaces")
  let store = Some(store_uri)
  let input = {
    ..Input::fixture(""),
    workspace: Some(Independent(store=store_uri, directory=None)),
    file_candidates: [@pathx.Relative("shared.mbt")],
  }
  assert_true(Entry(input).editor_controls(English, input).can_attach)
  let (typed, _) = Model(input).update(
    input,
    TextChanged("@shared"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(typed.active(input).completion is None)
  let reading = attachment_step(
    Model(input),
    input,
    ImageRead(input.identity, store, @image_input.Reading),
  )
  let chosen = attachment_step(
    reading,
    input,
    ImageRead(
      input.identity,
      store,
      @image_input.DocumentsReady([
        { name: "first.png", data_base64: "YQ==", native_path: None, },
        { name: "second.pdf", data_base64: "Yg==", native_path: None, },
      ]),
    ),
  )
  let requests = chosen.active(input).attachment_requests
  assert_eq(requests.length(), 2)
  assert_true(chosen.active(input).can_send(input))
  let uploading = attachment_step(chosen, input, SubmitRequested)
  assert_false(uploading.active(input).can_send(input))
  let actions : Array[Action] = []
  let (first_imported, _) = uploading.update(
    input,
    AttachmentsImported(
      identity=input.identity,
      workspace=store_uri,
      sequence=input.submission_sequence,
      first=requests[0].id,
      draft=input.draft,
      choice=None,
      paths=[(requests[0].id, ".openseek/attachments/1/first.png")],
      failure=Some(Bridge(@interop.External("disk full"))),
    ),
    Msg::test_emit(),
    action => {
      actions.push(action)
      @cmd.none
    },
  )
  assert_true(
    actions is [ConversationDirectoryRequested(identity~, recreate=false)] &&
    identity == input.identity,
  )
  assert_eq(first_imported.active(input).attachment_requests.length(), 1)
  let allocated = {
    ..input,
    workspace: Some(
      Independent(
        store=store_uri,
        directory=Some(
          @common.Uri::file("/host/conversation/workspaces/composer-test"),
        ),
      ),
    ),
  }
  let after_alloc = first_imported.active(allocated)
  assert_eq(after_alloc.attachment_requests.length(), 1)
  assert_true(
    after_alloc.attachment_requests[0].phase
    is AttachmentStaged(name="second.pdf"),
  )
  let (file_menu, _) = first_imported.update(
    allocated,
    TextChanged("@shared"),
    Msg::test_emit(),
    Action::test_emit(),
  )
  assert_true(
    file_menu.active(allocated).completion is Some({ kind: Files, .. }),
  )
  let retry = attachment_step(first_imported, allocated, SubmitRequested)
  let (done, _) = retry.update(
    allocated,
    AttachmentsImported(
      identity=input.identity,
      workspace=store_uri,
      sequence=allocated.submission_sequence,
      first=requests[1].id,
      draft=after_alloc.draft,
      choice=None,
      paths=[(requests[1].id, ".openseek/attachments/2/second.pdf")],
      failure=None,
    ),
    Msg::test_emit(),
    action => {
      actions.push(action)
      @cmd.none
    },
  )
  assert_true(
    actions.last() is Some(DraftSubmitted(draft~, ..)) &&
    draft.mentions.length() == 2,
  )
  let settled = done.active(allocated)
  assert_true(settled.attachment_requests.is_empty())
  let missing = { ..allocated, workspace: None, }
  assert_false(settled.editor_controls(English, missing).can_attach)
}
