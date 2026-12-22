///|
fn pdf_capture_model() -> (Model, @fileeditor.Ctx, @common.Uri) raise {
  let (model, ctx, path) = office_selection_model()
  guard model.active_conversation() is Some(conv) else {
    fail("missing conversation")
  }
  let model = model.replace_conversation({
    ..conv,
    engine_model: Deepseek(V4Flash),
  })
  let docs = model.file_panel.docs.copy()
  let doc = docs[path]
  docs[path] = {
    ..doc,
    state: TabPdf(sig="pdf:1", document={
      bytes: b"%PDF",
      generation: 7,
      status: PdfReady,
      page: 1,
      pages: Some(2),
      rotation: 0,
      search: None,
      outline: [],
      password: "",
      edit_mode: false,
      text_lines: PdfTextLinesIdle,
      write: Idle,
      failed_edits: [],
      known_sigs: [],
      undo_stack: [],
      redo_stack: [],
    }),
  }
  ({ ..model, file_panel: { ..model.file_panel, docs, }, }, ctx, path)
}

///|
fn captured(
  ctx : @fileeditor.Ctx,
  path : @common.Uri,
  generation~ : Int32 = 7,
) -> Msg {
  FileEditor(
    @fileeditor.PdfCaptureFinished(
      owner=ctx.owner,
      epoch=ctx.request_epoch,
      path~,
      sig="pdf:1",
      generation~,
      result=Ok({
        url: "data:image/png;base64,capture",
        text: None,
        source: { "document": { "sha256": "fixture" }, "regions": [] },
        regions: [],
        rotation: 0,
      }),
    ),
  )
}

///|
test "PDF region capture offers feedback without changing the composer and is pure" {
  let (model, ctx, path) = pdf_capture_model()
  assert_true(model.can_attach_pdf_capture())
  // No DOM exists in the test: constructing the capture command must not read it.
  let (_, requested) = update_msg(
    test_dispatch(),
    FileEditor(@fileeditor.PdfCaptureRequested),
    model,
  )
  assert_true(requested.file_panel.docs == model.file_panel.docs)
  let (_, first) = update_msg(test_dispatch(), captured(ctx, path), model)
  let (_, again) = update_msg(test_dispatch(), captured(ctx, path), model)
  assert_eq(first.file_panel.pdf_capture_id, 1L)
  assert_true(first.file_panel == again.file_panel)
  let input = first.composer_input()
  let repeated = again.composer_input()
  assert_true(input.draft.images == repeated.draft.images)
  assert_true(input.draft.images.is_empty())
  guard first.file_panel.pdf_capture is Some(draft) else {
    fail("missing feedback preview")
  }
  assert_eq(draft.preview.capture.url, "data:image/png;base64,capture")
  assert_true(input.draft.task == model.composer_input().draft.task)
}

///|
test "repeated identical screenshots get distinct identities and reject retired callbacks" {
  let (model, ctx, path) = pdf_capture_model()
  let (_, first) = update_msg(test_dispatch(), captured(ctx, path), model)
  guard first.file_panel.pdf_capture is Some(old) else {
    fail("missing capture")
  }
  let (_, second) = update_msg(test_dispatch(), captured(ctx, path), first)
  assert_eq(second.file_panel.pdf_capture_id, 2L)
  guard second.file_panel.pdf_capture is Some(current) else {
    fail("missing second capture")
  }
  assert_true(old.preview.id != current.preview.id)
  let (_, unchanged) = update_msg(
    test_dispatch(),
    FileEditor(@fileeditor.PdfCaptureDismissed(old.preview)),
    second,
  )
  assert_true(unchanged.file_panel == second.file_panel)
  let (_, edited) = update_msg(
    test_dispatch(),
    FileEditor(
      @fileeditor.PdfCaptureFeedbackChanged(current.preview, "Keep this"),
    ),
    second,
  )
  assert_eq(edited.file_panel.pdf_capture_id, 2L)
}

///|
test "capture requests preserve an existing screenshot with or without comment" {
  let (model, ctx, path) = pdf_capture_model()
  let (_, model) = update_msg(test_dispatch(), captured(ctx, path), model)
  guard model.file_panel.pdf_capture is Some(draft) else {
    fail("missing screenshot")
  }
  for comment in ["", "Keep the captured region"] {
    let (_, model) = update_msg(
      test_dispatch(),
      FileEditor(@fileeditor.PdfCaptureFeedbackChanged(draft.preview, comment)),
      model,
    )
    let msg = FileEditor(@fileeditor.PdfCaptureRequested)
    let (_, first) = update_msg(test_dispatch(), msg, model)
    let (_, again) = update_msg(test_dispatch(), msg, model)
    assert_true(first == model)
    assert_true(again == model)
  }
}

///|
test "capture requests preserve a pinned Office annotation without running browser effects" {
  let (model, ctx, path) = office_selection_model()
  let (_, pending) = update_msg(
    test_dispatch(),
    root_office_selection(ctx, path, "Selected text"),
    model,
  )
  guard pending.file_panel.pending_office_selection(file_ctx(pending))
    is Some(preview) else {
    fail("missing Office selection")
  }
  let (_, drafting) = update_msg(
    test_dispatch(),
    FileEditor(@fileeditor.OfficeFeedbackChanged(preview, "Keep this draft")),
    pending,
  )
  let msg = FileEditor(@fileeditor.PdfCaptureRequested)
  let (_, first) = update_msg(test_dispatch(), msg, drafting)
  let (_, again) = update_msg(test_dispatch(), msg, drafting)
  assert_true(first == drafting)
  assert_true(again == drafting)
}

///|
test "retired PDF capture and a closed panel cannot add an image" {
  let (model, ctx, path) = pdf_capture_model()
  let (_, stale) = update_msg(
    test_dispatch(),
    captured(ctx, path, generation=6),
    model,
  )
  assert_true(stale.composer_input().draft.images.is_empty())
  assert_true(stale.file_panel.pdf_capture is None)
  let (_, closed) = update_msg(test_dispatch(), captured(ctx, path), {
    ..model,
    right_panel_open: false,
  })
  assert_true(closed.composer_input().draft.images.is_empty())
  assert_true(closed.file_panel.pdf_capture is None)
  let other = {
    ..ctx,
    owner: @interop.Host({ ..ctx.owner.host().unwrap(), session: "other", }),
  }
  let (_, switched) = update_msg(test_dispatch(), captured(other, path), model)
  assert_true(switched.composer_input().draft.images.is_empty())
  assert_true(switched.file_panel.pdf_capture is None)
}

///|
test "unsupported image model refuses PDF screenshots and explains declined feedback without losing drafts" {
  let (model, ctx, path) = pdf_capture_model()
  guard model.active_conversation() is Some(conv) else {
    fail("missing conversation")
  }
  let model = model.replace_conversation({
    ..conv,
    engine_model: Deepseek(V4Pro),
  })
  assert_false(model.can_attach_pdf_capture())
  let (_, rejected) = update_msg(test_dispatch(), captured(ctx, path), model)
  assert_true(rejected.composer_input().draft.images.is_empty())
  assert_true(rejected.file_panel.pdf_capture is None)
  let (model, ctx, path) = pdf_capture_model()
  let (_, pending) = update_msg(test_dispatch(), captured(ctx, path), model)
  guard pending.file_panel.pdf_capture is Some(draft) else {
    fail("missing screenshot")
  }
  let (_, pending) = update_msg(
    test_dispatch(),
    FileEditor(
      @fileeditor.PdfCaptureFeedbackChanged(draft.preview, "Keep this"),
    ),
    pending,
  )
  guard pending.active_conversation() is Some(conv) else {
    fail("missing conversation")
  }
  let pending = pending.replace_conversation({
    ..conv,
    engine_model: Deepseek(V4Pro),
  })
  let msg = FileEditor(@fileeditor.PdfCaptureSubmissionDeclined(draft.preview))
  // Commands remain inert without a browser; equal inputs give equal models.
  let (_, first) = update_msg(test_dispatch(), msg, pending)
  let (_, again) = update_msg(test_dispatch(), msg, pending)
  assert_true(first == again)
  assert_true(first.file_panel == pending.file_panel)
  assert_true(first.composer_input().draft == pending.composer_input().draft)
  assert_eq(first.notifications.length(), 1)
  assert_eq(
    first.notifications[0].message.text(pending.locale),
    @fileeditor.capture_submission_declined_message(pending.locale),
  )
  let stale = { ..draft.preview, generation: draft.preview.generation - 1, }
  let (_, unchanged) = update_msg(
    test_dispatch(),
    FileEditor(@fileeditor.PdfCaptureSubmissionDeclined(stale)),
    pending,
  )
  assert_true(unchanged == pending)
}

///|
test "PDF feedback edits are pure and stale checkbox callbacks cannot change Batch" {
  let (model, ctx, path) = pdf_capture_model()
  let (_, model) = update_msg(test_dispatch(), captured(ctx, path), model)
  guard model.file_panel.pdf_capture is Some(draft) else {
    fail("missing capture")
  }
  let preview = draft.preview
  for
    msg in [
      FileEditor(
        @fileeditor.PdfCaptureFeedbackChanged(preview, "Keep this instruction"),
      ),
      FileEditor(@fileeditor.PdfCaptureBatchChanged(preview, true)),
    ] {
    let (_, first) = update_msg(test_dispatch(), msg, model)
    let (_, again) = update_msg(test_dispatch(), msg, model)
    assert_true(first.file_panel == again.file_panel)
  }
  let (_, batched) = update_msg(
    test_dispatch(),
    FileEditor(@fileeditor.PdfCaptureBatchChanged(preview, true)),
    model,
  )
  assert_true(batched.file_panel.pdf_capture_batch)
  assert_false(model.file_panel.pdf_capture_batch)
  let stale = { ..preview, generation: preview.generation - 1, }
  let (_, ignored) = update_msg(
    test_dispatch(),
    FileEditor(@fileeditor.PdfCaptureBatchChanged(stale, false)),
    batched,
  )
  assert_true(ignored.file_panel.pdf_capture_batch)
  let (_, dismissed) = update_msg(
    test_dispatch(),
    FileEditor(@fileeditor.PdfCaptureDismissed(preview)),
    batched,
  )
  assert_true(dismissed.file_panel.pdf_capture is None)
  assert_true(dismissed.file_panel.pdf_capture_batch)
  let (_, next) = update_msg(test_dispatch(), captured(ctx, path), dismissed)
  assert_true(next.file_panel.pdf_capture_batch)
  assert_true(next.file_panel.pdf_capture is Some({ comment: "", .. }))
}

///|
test "PDF text edit refusals and conflicts surface a visible error toast" {
  let (model, ctx, path) = pdf_capture_model()
  let (_, editing) = update_msg(
    test_dispatch(),
    FileEditor(@fileeditor.PdfEditModeToggled),
    model,
  )
  let sample_line : @protocol.PdfEditableLine = {
    page: 1,
    line_id: "p1:s0:o3-3:l0",
    line_ids: ["p1:s0:o3-3:l0"],
    expected_line_texts: ["Original line"],
    min_x: 72.0,
    min_y: 700.0,
    max_x: 240.0,
    max_y: 716.0,
    trimmed_min_x: 72.0,
    trimmed_min_y: 700.0,
    trimmed_max_x: 240.0,
    trimmed_max_y: 716.0,
    baseline_x: 72.0,
    baseline_y: 703.2,
    text: "Original line",
    font_size_user: 12.0,
    font_weight: 400,
    font_family: "Helvetica",
    is_serif: false,
    is_monospace: false,
    is_bold: false,
    is_italic: false,
    text_color: "#000000",
    spans: [],
    is_multiline_paragraph: false,
    wrap_width_user: 168.0,
    line_leading_user: 16.8,
    first_line_indent_user: 0.0,
    editable: true,
  }
  let (_, loaded) = update_msg(
    test_dispatch(),
    FileEditor(
      @fileeditor.PdfTextLinesLoaded(
        owner=ctx.owner,
        epoch=ctx.request_epoch,
        path~,
        sig="pdf:1",
        generation=7,
        result=Ok(PdfTextLines(sig="pdf:1", lines=[sample_line])),
      ),
    ),
    editing,
  )
  assert_true(loaded.notifications.is_empty())
  let (_, saving) = update_msg(
    test_dispatch(),
    FileEditor(
      @fileeditor.PdfTextEditCommitted(
        owner=ctx.owner,
        epoch=ctx.request_epoch,
        path~,
        generation=7,
        edit={
          path: path.path,
          expected_sig: "pdf:1",
          page: 1,
          line_id: sample_line.line_id,
          line_ids: sample_line.line_ids,
          expected_text: sample_line.text,
          expected_line_texts: sample_line.expected_line_texts,
          replacement_text: "🚀",
          segments: [],
          wrap_width_user: None,
          line_leading_user: None,
        },
      ),
    ),
    loaded,
  )
  let (_, refused) = update_msg(
    test_dispatch(),
    FileEditor(
      @fileeditor.PdfTextEditFinished(
        owner=ctx.owner,
        epoch=ctx.request_epoch,
        path~,
        sig="pdf:1",
        generation=7,
        page=1,
        result=Ok(PdfTextRefused(message="Missing glyph U+1F680")),
      ),
    ),
    saving,
  )
  assert_eq(refused.notifications.length(), 1)
}
