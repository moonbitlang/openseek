///|
fn pdf_fixture() -> (State, Ctx, @common.Uri, PdfDocument) raise {
  let path = test_file("report.pdf")
  let ctx = { ..test_ctx(), open_files: [path], active_file: Some(path), }
  let document = decode_pdf_document(@base64.encode(b"%PDF-1.7 fixture"), 7).unwrap()
  let docs : Map[@common.Uri, Doc] = Map([])
  docs[path] = {
    name: "report.pdf",
    state: TabPdf(document~, sig="pdf:1"),
    review: None,
    stale: false,
  }
  ({ ..owned_state(), docs, pdf_generation: 7, }, ctx, path, document)
}

///|
fn pdf_in(state : State, path : @common.Uri) -> PdfDocument raise {
  guard state.docs.get(path) is Some({ state: TabPdf(document~, ..), .. }) else {
    fail("expected a PDF tab")
  }
  document
}

///|
test "PDF Changes preserves the manual tree preference during loading and activation" {
  let (fixture, ctx, path, _) = pdf_fixture()
  let change : ChangedFile = {
    path: Relative("report.pdf"),
    original_path: None,
    index_status: " ",
    worktree_status: "M",
    kind: ChangeModified,
  }
  let (_, loading) = open_changed_document(
    test_emit(),
    { ..owned_state(), tree_open: true, },
    ctx,
    change,
    had_active=false,
  )
  assert_true(loading.tree_open)
  assert_true(loading.docs[path].state is TabLoading)
  // Reopening either the pending review or its loaded PDF must apply the
  // same layout without waiting for another working-tree reply.
  for doc_state in [TabLoading, fixture.docs[path].state] {
    let docs = loading.docs.copy()
    docs[path] = { ..docs[path], state: doc_state, }
    let (_, activated) = open_changed_document(
      test_emit(),
      { ..loading, docs, tree_open: true, },
      ctx,
      change,
      had_active=true,
    )
    assert_true(activated.tree_open)
    assert_eq(activated.review_generation, loading.review_generation)
  }
}

///|
test "a tree manually reopened during the initial PDF read stays open" {
  let (state, ctx, path, _) = pdf_fixture()
  let docs = state.docs.copy()
  docs[path] = { ..docs[path], state: TabLoading, }
  let (_, reopened) = update(
    test_emit(),
    ToggleTree,
    { ..state, docs, tree_open: false, },
    ctx,
  )
  assert_true(reopened.tree_open)
  let (_, loaded) = update(
    test_emit(),
    FileLoaded(
      owner=ctx.owner,
      epoch=0,
      path~,
      name="report.pdf",
      file=Office(
        data_base64=@base64.encode(b"%PDF-1.7 fixture"),
        media_type="application/pdf",
        sig="pdf:1",
      ),
      file_link_generation=None,
      review_generation=None,
      range=None,
      annotation=None,
    ),
    reopened,
    ctx,
  )
  assert_true(loaded.docs[path].state is TabPdf(..))
  assert_true(loaded.tree_open)
}

///|
test "PDF callbacks belong to the active file revision and runtime" {
  let (state, ctx, path, _) = pdf_fixture()
  assert_true(state.accepts_pdf_callback(ctx, ctx.owner, 0, path, "pdf:1", 7))
  assert_false(
    state.accepts_pdf_callback(
      ctx,
      @interop.Host({ ..ctx.owner.host().unwrap(), session: "other", }),
      0,
      path,
      "pdf:1",
      7,
    ),
  )
  assert_false(state.accepts_pdf_callback(ctx, ctx.owner, 1, path, "pdf:1", 7))
  assert_false(
    state.accepts_pdf_callback(
      ctx,
      ctx.owner,
      0,
      test_file("other.pdf"),
      "pdf:1",
      7,
    ),
  )
  assert_false(state.accepts_pdf_callback(ctx, ctx.owner, 0, path, "pdf:2", 7))
  assert_false(state.accepts_pdf_callback(ctx, ctx.owner, 0, path, "pdf:1", 6))
  assert_false(
    state.accepts_pdf_callback(
      { ..ctx, active_file: None, },
      ctx.owner,
      0,
      path,
      "pdf:1",
      7,
    ),
  )
  let docs = state.docs.copy()
  docs[path] = { ..docs[path], stale: true, }
  assert_false(
    { ..state, docs, }.accepts_pdf_callback(ctx, ctx.owner, 0, path, "pdf:1", 7),
  )
  let closed = { ..state, docs: Map([]), }
  assert_false(closed.accepts_pdf_callback(ctx, ctx.owner, 0, path, "pdf:1", 7))
}

///|
test "PDF remount preserves the parked page and retires old callbacks" {
  let (state, ctx, path, document) = pdf_fixture()
  let state = state.with_pdf_document(path, {
    ..document,
    status: PdfReady,
    page: 2,
    pages: Some(3),
    rotation: 90,
  })
  let doc = state.docs[path].prepare_pdf_runtime(8)
  let state = state
    .record_pdf_generation(doc)
    .with_pdf_document(path, {
      ..pdf_in(state, path),
      generation: 8,
      status: PdfLoading,
    })
  let (_, pending) = apply_pdf_event(
    state,
    path,
    pdf_in(state, path),
    "{\"status\":\"page\",\"page\":1}",
  )
  assert_true(pdf_in(pending, path).page == 2)
  let (_, ready) = apply_pdf_event(
    pending,
    path,
    pdf_in(pending, path),
    "{\"status\":\"ready\",\"pages\":3}",
  )
  assert_true(pdf_in(ready, path).status is PdfReady)
  assert_true(pdf_in(ready, path).page == 2)
  assert_true(pdf_in(ready, path).rotation == 90)
  assert_true(ready.pdf_generation == 8)
  assert_false(ready.accepts_pdf_callback(ctx, ctx.owner, 0, path, "pdf:1", 7))
  let (_, unchanged) = update_pdf(
    ready,
    ctx,
    PdfStateChanged(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      event="{\"status\":\"error\",\"message\":\"late failure\"}",
    ),
  )
  assert_true(unchanged == ready)
}

///|
test "PDF event decoding rejects malformed counts without losing the document" {
  let (state, _, path, document) = pdf_fixture()
  for
    raw in [
      "invalid", "null", "{\"status\":\"ready\",\"pages\":null}", "{\"status\":\"ready\",\"pages\":0}",
      "{\"status\":\"ready\",\"pages\":1.5}", "{\"status\":\"ready\",\"pages\":2147483648}",
      "{\"status\":\"rotation\",\"rotation\":45}", "{\"status\":\"search\",\"current\":2,\"total\":1}",
      "{\"status\":\"password\",\"incorrect\":null}", "{\"status\":\"unknown\"}",
    ] {
    let (_, next) = apply_pdf_event(state, path, document, raw)
    assert_true(next == state)
  }
  let (_, ready) = apply_pdf_event(
    state, path, document, "{\"status\":\"ready\",\"pages\":2}",
  )
  let (_, paged) = apply_pdf_event(
    ready,
    path,
    pdf_in(ready, path),
    "{\"status\":\"page\",\"page\":2}",
  )
  assert_true(pdf_in(paged, path).page == 2)
  let (_, found) = apply_pdf_event(
    paged,
    path,
    pdf_in(paged, path),
    "{\"status\":\"search\",\"current\":1,\"total\":2}",
  )
  assert_true(pdf_in(found, path).search == Some((1, 2)))
}

///|
test "PDF passwords clear on submission retry and cancellation" {
  let (state, ctx, path, document) = pdf_fixture()
  let (_, required) = apply_pdf_event(
    state, path, document, "{\"status\":\"password\",\"incorrect\":false}",
  )
  let (_, typed) = update_pdf(
    required,
    ctx,
    PdfPasswordChanged("first attempt"),
  )
  let (_, submitted) = update_pdf(typed, ctx, PdfPasswordSubmitted)
  assert_true(pdf_in(submitted, path).password == "")
  assert_true(pdf_in(submitted, path).status is PdfLoading)
  let (_, retry) = apply_pdf_event(
    submitted,
    path,
    pdf_in(submitted, path),
    "{\"status\":\"password\",\"incorrect\":true}",
  )
  assert_true(pdf_in(retry, path).status is PdfPasswordRequired(incorrect=true))
  let (_, cancelled) = update_pdf(retry, ctx, PdfPasswordCancelled)
  assert_true(pdf_in(cancelled, path).status is PdfFailed(_))
  assert_true(pdf_in(cancelled, path).password == "")
  assert_false(
    cancelled.accepts_pdf_callback(ctx, ctx.owner, 0, path, "pdf:1", 7),
  )
  let (_, late) = update_pdf(
    cancelled,
    ctx,
    PdfStateChanged(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      event="{\"status\":\"ready\",\"pages\":2}",
    ),
  )
  assert_true(late == cancelled)
}

///|
test "PDF binary replies retain original bytes and recover from failed loads" {
  let (state, ctx, path, _) = pdf_fixture()
  let file = FileContent::from_reply(
    @protocol.BinaryContent(
      data_base64=@base64.encode(b"%PDF-1.7 exact bytes"),
      media_type="application/pdf",
      sig="pdf:2",
    ),
  )
  let (_, loaded) = update_inner(
    test_emit(),
    FileLoaded(
      owner=ctx.owner,
      epoch=0,
      path~,
      name="report.pdf",
      file~,
      file_link_generation=None,
      review_generation=None,
      range=None,
      annotation=None,
    ),
    state,
    ctx,
  )
  let document = pdf_in(loaded, path)
  assert_true(document.bytes == b"%PDF-1.7 exact bytes")
  assert_true(document.status is PdfLoading)
  assert_true(document.generation == 8)
  assert_false(loaded.accepts_pdf_callback(ctx, ctx.owner, 0, path, "pdf:1", 7))
  let (_, failed) = apply_pdf_event(
    loaded, path, document, "{\"status\":\"error\",\"message\":\"Invalid PDF structure.\"}",
  )
  assert_true(
    pdf_in(failed, path).status
    is PdfFailed("Could not preview this PDF. Try reopening the file."),
  )
  assert_true(decode_pdf_document("***invalid base64***", 9) is Err(_))
}

///|
test "PDF failures use the current locale without exposing runtime details" {
  let (state, ctx, path, _) = pdf_fixture()
  let ctx = { ..ctx, locale: @i18n.SimplifiedChinese, }
  let event : Json = {
    "status": "error",
    "message": "Error: invalid payload at /private/tmp/internal-parser.js:42",
  }
  let (_, failed) = update_pdf(
    state,
    ctx,
    PdfStateChanged(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      event=event.stringify(),
    ),
  )
  assert_true(
    pdf_in(failed, path).status
    is PdfFailed("无法预览此 PDF。请重新打开文件。"),
  )
  let event : Json = {
    "status": "selection-error",
    "message": "Invalid selector: internal document JSON",
  }
  let (_, unavailable) = update_pdf(
    state,
    ctx,
    PdfStateChanged(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      event=event.stringify(),
    ),
  )
  assert_true(unavailable.error is Some(OfficeSelectionFailed))
  assert_true(
    decode_pdf_document("***invalid base64***", 9) is Err(PdfPreviewFailed),
  )
  assert_true(
    render_office_document(
      "report.docx",
      test_file("report.docx"),
      "***invalid base64***",
    )
    is Err(OfficePreviewFailed),
  )
  assert_true(
    render_office_document(
      "report.docx",
      test_file("report.docx"),
      @base64.encode(b"invalid Office package"),
    )
    is Err(OfficePreviewFailed),
  )
}

///|
test "read failure notices do not double-terminate localized failures" {
  let locales : Array[@i18n.Locale] = [
    @i18n.English,
    @i18n.Spanish,
    @i18n.SimplifiedChinese,
    @i18n.TraditionalChinese,
    @i18n.Japanese,
  ]
  for locale in locales {
    let rendered = dynamic_text(
      locale,
      DReadFailed(
        "moonbit-slide.pptx",
        Failure::OfficePreviewFailed.text(locale),
      ),
    )
    assert_false(rendered.has_suffix(".."))
    assert_false(rendered.has_suffix("。。"))
  }
  assert_eq(
    dynamic_text(
      @i18n.English,
      DReadFailed(
        "main.mbt",
        Diagnostic("permission denied").text(@i18n.English),
      ),
    ),
    "Could not read main.mbt: permission denied.",
  )
  // Ellipsis (Cloud 409 Busy), trailing whitespace, closing quotes, and empty strings.
  assert_eq(
    dynamic_text(
      @i18n.English,
      DReadFailed("deck.pptx", "Session is busy…  "),
    ),
    "Could not read deck.pptx: Session is busy…",
  )
  assert_eq(
    dynamic_text(@i18n.English, DReadFailed("deck.pptx", "See \"notes.\"")),
    "Could not read deck.pptx: See \"notes.\"",
  )
  assert_eq(
    dynamic_text(
      @i18n.SimplifiedChinese,
      DReadFailed("deck.pptx", "见「说明。」"),
    ),
    "无法读取 deck.pptx：见「说明。」",
  )
  assert_eq(with_sentence_end("   ", "."), "")
  // Empty/whitespace details omit dangling colons and double spaces, and
  // leading whitespace in a detail does not create double spaces after `: `.
  assert_eq(
    dynamic_text(@i18n.English, DReadFailed("deck.pptx", "   ")),
    "Could not read deck.pptx.",
  )
  assert_eq(
    dynamic_text(
      @i18n.English,
      DReadFailed("deck.pptx", "  permission denied "),
    ),
    "Could not read deck.pptx: permission denied.",
  )
  assert_eq(
    dynamic_text(@i18n.English, DChangesFailed("")),
    "Could not load changed files. Click Changes to retry.",
  )
  assert_eq(
    dynamic_text(@i18n.SimplifiedChinese, DChangesFailed("  ")),
    "无法加载更改的文件。点击“更改”重试。",
  )
  assert_eq(
    dynamic_text(@i18n.English, DCommitFailed("Session is busy.")),
    "Could not load this commit: Session is busy.",
  )
  assert_eq(
    dynamic_text(@i18n.English, DChangesFailed("Request timed out.")),
    "Could not load changed files: Request timed out. Click Changes to retry.",
  )
  assert_eq(
    dynamic_text(@i18n.SimplifiedChinese, DChangesFailed("请求超时。")),
    "无法加载更改的文件：请求超时。点击“更改”重试。",
  )
}

///|
test "PDF in-place text edit mode transitions, saves atomically, and recovers from conflicts" {
  let (state, ctx, path, document) = pdf_fixture()
  let (_, ready) = apply_pdf_event(
    state, path, document, "{\"status\":\"ready\",\"pages\":2}",
  )
  let (_, paged) = apply_pdf_event(
    ready,
    path,
    pdf_in(ready, path),
    "{\"status\":\"page\",\"page\":2}",
  )
  // Enter edit mode on a ready host PDF
  let (_, editing) = update_pdf(paged, ctx, PdfEditModeToggled)
  assert_true(editing.is_pdf_text_editing(ctx))
  assert_true(pdf_in(editing, path).text_lines is PdfTextLinesLoading)
  let sample_line = pdf_test_line(
    2, "p2:s0:o3-3:l0", 72.0, 705.5, 274.34, 728.62, 72.0, 710.0, "Second page selection",
    20.0,
  )
  let (_, loaded_lines) = update_pdf(
    editing,
    ctx,
    PdfTextLinesLoaded(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      result=Ok(PdfTextLines(sig="pdf:1", lines=[sample_line])),
    ),
  )
  assert_eq(
    pdf_in(loaded_lines, path).text_lines,
    PdfTextLinesReady([sample_line]),
  )
  // Commit an inline replacement
  let (_, saving) = update_pdf(
    loaded_lines,
    ctx,
    PdfTextEditCommitted(owner=ctx.owner, epoch=0, path~, generation=7, edit={
      path: path.path,
      expected_sig: "pdf:1",
      page: 2,
      source: [{ id: "p2:s0:o3-3:l0", text: "Second page selection", }],
      segments: [{ span_index: Some(0), text: "Second page edited", }],
      wrap_width_user: None,
      line_leading_user: None,
    }),
  )
  assert_eq(
    saving.pdf_write(path).queue()[0].edit.source[0].id,
    "p2:s0:o3-3:l0",
  )
  // While write is active, watcher StatsLoaded must not start a competing reload
  let (_, during_save_stat) = update(
    test_emit(),
    StatsLoaded(
      owner=ctx.owner,
      epoch=0,
      stats=[{ path, signature: Present("pdf:2"), }],
      recheck_diagnostics=false,
    ),
    saving,
    ctx,
  )
  assert_eq(
    during_save_stat.pdf_write(path).queue()[0].edit.source[0].id,
    "p2:s0:o3-3:l0",
  )
  assert_true(during_save_stat.is_pdf_text_editing(ctx))
  // Conflict unlocks write and reports PdfEditConflict without losing edit_mode
  let (_, conflicted) = update_pdf(
    saving,
    ctx,
    PdfTextEditFinished(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      page=2,
      result=Ok(PdfTextConflict(current_sig=Some("pdf:external"))),
    ),
  )
  assert_eq(conflicted.pdf_write(path), Idle)
  assert_true(conflicted.is_pdf_text_editing(ctx))
  assert_true(conflicted.error is Some(PdfEditConflict))
  // Successful save keeps status == PdfReady (no full-screen loading flash),
  // advances sig + generation, pushes undo_stack, and preserves page=2 and edit_mode=true
  let second_line = pdf_test_line(
    2, "p2:s0:o5-5:l1", 72.0, 676.8, 280.0, 691.5, 72.0, 680.0, "PDF attachments retain source references",
    12.0,
  )
  let updated_line = {
    ..sample_line,
    text: "Second page edited",
    source: [{ id: sample_line.line_id(), text: "Second page edited", }],
  }
  let orig_bytes = document.bytes
  let new_pdf = b"%PDF-1.7 edited"
  let (_, saved) = update_pdf(
    saving,
    ctx,
    PdfTextEditFinished(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      page=2,
      result=Ok(
        PdfTextSaved(data_base64=@base64.encode(new_pdf), sig="pdf:2", lines=[
          updated_line, second_line,
        ]),
      ),
    ),
  )
  assert_true(saved.error is None)
  guard saved.docs.get(path)
    is Some({ state: TabPdf(document=after, sig~), .. }) else {
    fail("expected updated TabPdf")
  }
  assert_eq(sig, "pdf:2")
  assert_eq(after.bytes, new_pdf)
  assert_eq(after.undo_stack, [(2, orig_bytes)])
  assert_eq(after.redo_stack, [])
  assert_true(after.status is PdfReady)
  assert_eq(after.generation, 8)
  assert_eq(after.page, 2)
  assert_true(after.edit_mode)
  assert_eq(after.text_lines, PdfTextLinesReady([updated_line, second_line]))
  // Undo (`PdfEditUndoRequested`) restores `orig_bytes` and shifts `new_pdf` to `redo_stack`,
  // and Redo (`PdfEditRedoRequested`) reapplies `new_pdf`!
  let (_, undoing) = update_pdf(saved, ctx, PdfEditUndoRequested)
  assert_eq(undoing.pdf_write(path), Restoring(8, PdfHistoryUndo, after=None))
  let (_, undone) = update_pdf(
    undoing,
    ctx,
    PdfTextEditFinished(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:2",
      generation=8,
      page=2,
      result=Ok(
        PdfTextSaved(data_base64=@base64.encode(orig_bytes), sig="pdf:3", lines=[
          sample_line, second_line,
        ]),
      ),
    ),
  )
  assert_eq(pdf_in(undone, path).bytes, orig_bytes)
  assert_eq(pdf_in(undone, path).undo_stack, [])
  assert_eq(pdf_in(undone, path).redo_stack, [(2, new_pdf)])
  let (_, redoing) = update_pdf(undone, ctx, PdfEditRedoRequested)
  assert_eq(redoing.pdf_write(path), Restoring(9, PdfHistoryRedo, after=None))
  let (_, redone) = update_pdf(
    redoing,
    ctx,
    PdfTextEditFinished(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:3",
      generation=9,
      page=2,
      result=Ok(
        PdfTextSaved(data_base64=@base64.encode(new_pdf), sig="pdf:2", lines=[
          updated_line, second_line,
        ]),
      ),
    ),
  )
  assert_eq(pdf_in(redone, path).bytes, new_pdf)
  assert_eq(pdf_in(redone, path).undo_stack, [(2, orig_bytes)])
  assert_eq(pdf_in(redone, path).redo_stack, [])
  // An in-flight watcher FileLoaded returning the same sig ("pdf:2") must be
  // deduplicated without resetting edit_mode, text_lines, or generation
  let (_, after_dup_read) = update(
    test_emit(),
    FileLoaded(
      owner=ctx.owner,
      epoch=0,
      path~,
      name="report.pdf",
      file=FileContent::Office(
        data_base64=@base64.encode(new_pdf),
        media_type="application/pdf",
        sig="pdf:2",
      ),
      file_link_generation=None,
      review_generation=None,
      range=None,
      annotation=None,
    ),
    redone,
    ctx,
  )
  assert_true(after_dup_read.is_pdf_text_editing(ctx))
  assert_eq(pdf_in(after_dup_read, path).generation, 10)
  assert_eq(pdf_in(after_dup_read, path).page, 2)
  assert_eq(
    pdf_in(after_dup_read, path).text_lines,
    PdfTextLinesReady([updated_line, second_line]),
  )
  // Second consecutive edit commits and saves cleanly with the updated sig + generation
  let (_, saving_second) = update_pdf(
    after_dup_read,
    ctx,
    PdfTextEditCommitted(owner=ctx.owner, epoch=0, path~, generation=10, edit={
      path: path.path,
      expected_sig: "pdf:2",
      page: 2,
      source: [
        {
          id: "p2:s0:o5-5:l1",
          text: "PDF attachments retain source references",
        },
      ],
      segments: [{ span_index: Some(0), text: "PDF attachments edited twice", }],
      wrap_width_user: None,
      line_leading_user: None,
    }),
  )
  assert_eq(
    saving_second.pdf_write(path).queue()[0].edit.source[0].id,
    "p2:s0:o5-5:l1",
  )
}

///|
test "steady-state PDF runtime events during edit mode do not remount or raise selection errors" {
  let (fixture, ctx, path, document) = pdf_fixture()
  let sample_line : @protocol.PdfEditableLine = {
    page: 1,
    source: [{ id: "p1:s0:o3-3:l0", text: "Editable line", }],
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
    text: "Editable line",
    spans: [],
    is_multiline_paragraph: false,
    wrap_width_user: 168.0,
    line_leading_user: 16.8,
    editable: true,
  }
  let docs = fixture.docs.copy()
  docs[path] = {
    ..docs[path],
    state: TabPdf(
      document={
        ..document,
        status: PdfReady,
        pages: Some(2),
        edit_mode: true,
        text_lines: PdfTextLinesReady([sample_line]),
      },
      sig="pdf:1",
    ),
  }
  let state = { ..fixture, docs, }
  let (_, after_sel_err) = update_pdf(
    dispatch=test_emit(),
    state,
    ctx,
    PdfStateChanged(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      event="{\"status\":\"selection-error\",\"message\":\"Transient input selection\"}",
    ),
  )
  assert_true(after_sel_err.error is None)
  assert_true(after_sel_err.is_pdf_text_editing(ctx))
}

///|
test "in-flight and out-of-order watcher FileLoaded or metadata-only sig drift never roll back or drop PDF saves" {
  let (fixture, ctx, path, document) = pdf_fixture()
  let line1 : @protocol.PdfEditableLine = {
    page: 1,
    source: [{ id: "p1:s0:o3-3:l0", text: "Line one", }],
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
    text: "Line one",
    spans: [],
    is_multiline_paragraph: false,
    wrap_width_user: 168.0,
    line_leading_user: 16.8,
    editable: true,
  }
  let docs = fixture.docs.copy()
  docs[path] = {
    ..docs[path],
    state: TabPdf(
      document={
        ..document,
        status: PdfReady,
        pages: Some(2),
        edit_mode: true,
        text_lines: PdfTextLinesReady([line1]),
      },
      sig="pdf:1",
    ),
  }
  let ready = { ..fixture, docs, }
  // 1. User commits Edit #1 (write is Some(_), RPC in flight)
  let (_, saving1) = update_pdf(
    dispatch=test_emit(),
    ready,
    ctx,
    PdfTextEditCommitted(owner=ctx.owner, epoch=0, path~, generation=7, edit={
      path: path.path,
      expected_sig: "pdf:1",
      page: 1,
      source: [{ id: "p1:s0:o3-3:l0", text: "Line one", }],
      segments: [{ span_index: Some(0), text: "Line one edited", }],
      wrap_width_user: None,
      line_leading_user: None,
    }),
  )
  assert_eq(
    saving1.pdf_write(path).queue()[0].edit.source[0].id,
    "p1:s0:o3-3:l0",
  )
  // While Edit #1 is in flight, an earlier watcher FileLoaded arrives with
  // drifted metadata sig ("pdf:1:xattr"); it must NOT clobber write or generation!
  let (_, during_save) = update(
    test_emit(),
    FileLoaded(
      owner=ctx.owner,
      epoch=0,
      path~,
      name="report.pdf",
      file=FileContent::Office(
        data_base64=@base64.encode(document.bytes),
        media_type="application/pdf",
        sig="pdf:1:xattr",
      ),
      file_link_generation=None,
      review_generation=None,
      range=None,
      annotation=None,
    ),
    saving1,
    ctx,
  )
  assert_eq(
    during_save.pdf_write(path).queue()[0].edit.source[0].id,
    "p1:s0:o3-3:l0",
  )
  assert_eq(pdf_in(during_save, path).generation, 7)
  // Edit #1 finishes and must be accepted cleanly (not dropped!)
  let bytes_v2 = b"%PDF-1.7 v2"
  let line1_v2 = {
    ..line1,
    text: "Line one edited",
    source: [{ id: line1.line_id(), text: "Line one edited", }],
  }
  let (_, saved1) = update_pdf(
    dispatch=test_emit(),
    during_save,
    ctx,
    PdfTextEditFinished(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      page=1,
      result=Ok(
        PdfTextSaved(data_base64=@base64.encode(bytes_v2), sig="pdf:2", lines=[
          line1_v2,
        ]),
      ),
    ),
  )
  assert_eq(pdf_in(saved1, path).bytes, bytes_v2)
  assert_eq(pdf_in(saved1, path).generation, 8)
  // 2. Out-of-order stale FileLoaded carrying superseded historical sig "pdf:1"
  //    arrives AFTER Edit #1 moved the tab to "pdf:2": must NOT roll backwards!
  let (_, after_stale_read) = update(
    test_emit(),
    FileLoaded(
      owner=ctx.owner,
      epoch=0,
      path~,
      name="report.pdf",
      file=FileContent::Office(
        data_base64=@base64.encode(document.bytes),
        media_type="application/pdf",
        sig="pdf:1",
      ),
      file_link_generation=None,
      review_generation=None,
      range=None,
      annotation=None,
    ),
    saved1,
    ctx,
  )
  guard after_stale_read.docs.get(path)
    is Some({ state: TabPdf(document=kept_doc, sig=kept_sig), .. }) else {
    fail("expected TabPdf")
  }
  assert_eq(kept_sig, "pdf:2")
  assert_eq(kept_doc.bytes, bytes_v2)
  assert_eq(kept_doc.generation, 8)
  // 3. Metadata-only FileLoaded ("pdf:2:icloud", identical bytes_v2!) updates
  //    sig in place without incrementing generation or tearing down edit lines,
  //    and the mounted overlay (holding sig="pdf:2", generation=8) can still commit Edit #2!
  let (_, after_meta_drift) = update(
    test_emit(),
    FileLoaded(
      owner=ctx.owner,
      epoch=0,
      path~,
      name="report.pdf",
      file=FileContent::Office(
        data_base64=@base64.encode(bytes_v2),
        media_type="application/pdf",
        sig="pdf:2:icloud",
      ),
      file_link_generation=None,
      review_generation=None,
      range=None,
      annotation=None,
    ),
    after_stale_read,
    ctx,
  )
  guard after_meta_drift.docs.get(path)
    is Some({ state: TabPdf(document=drift_doc, sig=drift_sig), .. }) else {
    fail("expected TabPdf after metadata drift")
  }
  assert_eq(drift_sig, "pdf:2:icloud")
  assert_eq(drift_doc.generation, 8)
  assert_true(drift_doc.status is PdfReady)
  assert_eq(drift_doc.text_lines, PdfTextLinesReady([line1_v2]))
  let (_, saving2) = update_pdf(
    dispatch=test_emit(),
    after_meta_drift,
    ctx,
    PdfTextEditCommitted(owner=ctx.owner, epoch=0, path~, generation=8, edit={
      path: path.path,
      expected_sig: "pdf:2",
      page: 1,
      source: [{ id: "p1:s0:o3-3:l0", text: "Line one edited", }],
      segments: [{ span_index: Some(0), text: "Line one edited twice", }],
      wrap_width_user: None,
      line_leading_user: None,
    }),
  )
  assert_eq(
    saving2.pdf_write(path).queue()[0].edit.source[0].id,
    "p1:s0:o3-3:l0",
  )
}

///|
fn pdf_test_line(
  page : Int32,
  line_id : String,
  min_x : Double,
  min_y : Double,
  max_x : Double,
  max_y : Double,
  baseline_x : Double,
  baseline_y : Double,
  text : String,
  font_size_user : Double,
) -> @protocol.PdfEditableLine {
  {
    page,
    source: [{ id: line_id, text, }],
    min_x,
    min_y,
    max_x,
    max_y,
    trimmed_min_x: min_x,
    trimmed_min_y: min_y,
    trimmed_max_x: max_x,
    trimmed_max_y: max_y,
    baseline_x,
    baseline_y,
    text,
    spans: [],
    is_multiline_paragraph: false,
    wrap_width_user: max_x - min_x,
    line_leading_user: font_size_user * 1.4,
    editable: true,
  }
}

///|
test "background PDF saves survive tab close and stop on a failed or ambiguous write" {
  let (fixture, ctx, path, document) = pdf_fixture()
  let a = pdf_test_line(1, "a", 10, 20, 50, 35, 10, 24, "Alpha", 12)
  let b = pdf_test_line(1, "b", 10, 40, 50, 55, 10, 44, "Beta", 12)
  let ready = fixture.with_pdf_document(path, {
    ..document,
    status: PdfReady,
    edit_mode: true,
    text_lines: PdfTextLinesReady([a, b]),
  })
  let commit = (l : @protocol.PdfEditableLine) => {
    Msg::PdfTextEditCommitted(owner=ctx.owner, epoch=0, path~, generation=7, edit={
      path: path.path,
      expected_sig: "pdf:1",
      page: 1,
      source: l.source,
      segments: [{ span_index: Some(0), text: l.text + "!", }],
      wrap_width_user: None,
      line_leading_user: None,
    })
  }
  let (_, first) = update_pdf(ready, ctx, commit(a))
  let (_, duplicate) = update_pdf(first, ctx, commit(a))
  assert_eq(duplicate.pdf_write(path), first.pdf_write(path))
  let (_, both) = update_pdf(first, ctx, commit(b))
  assert_eq(both.pdf_write(path).queue().length(), 2)
  let finish = (
    sig : String,
    generation : Int32,
    reply : @protocol.EditPdfTextReply,
  ) => {
    Msg::PdfTextEditFinished(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig~,
      generation~,
      page=1,
      result=Ok(reply),
    )
  }
  for
    signature in (
      [Missing, Failed("busy"), Present("external")] :
      Array[@protocol.FileSignature]) {
    let (_, observed) = update(
      test_emit(),
      StatsLoaded(
        owner=ctx.owner,
        epoch=0,
        stats=[{ path, signature, }],
        recheck_diagnostics=false,
      ),
      both,
      ctx,
    )
    assert_true(observed.pdf_jobs[path].recheck)
    assert_eq(observed.pdf_write(path), both.pdf_write(path))
    assert_eq(pdf_in(observed, path).bytes, document.bytes)
  }
  let (_, requested) = update_pdf(both, ctx, PdfEditUndoRequested)
  let (_, conflict) = update_pdf(
    requested,
    ctx,
    finish("pdf:1", 7, PdfTextConflict(current_sig=Some("other"))),
  )
  assert_eq(conflict.pdf_recovery[path].map(d => d.text), ["Alpha!", "Beta!"])
  assert_eq(conflict.pdf_write(path), Idle)
  let saved = (lines : Array[@protocol.PdfEditableLine]) => {
    finish(
      "pdf:1",
      7,
      PdfTextSaved(data_base64=@base64.encode(b"%PDF-2"), sig="pdf:2", lines~),
    )
  }
  let (_, retry) = update_pdf(conflict, ctx, commit(a))
  let (_, resolved) = update_pdf(retry, ctx, saved([a, b]))
  assert_eq(resolved.pdf_recovery[path].map(d => d.text), ["Beta!"])
  let (_, renumbered) = update_pdf(
    both,
    ctx,
    saved([a, { ..b, source: [{ id: "new-b", text: b.text, }], }]),
  )
  assert_eq(
    renumbered.pdf_write(path).queue()[0].id,
    both.pdf_write(path).queue()[1].id,
  )
  assert_eq(renumbered.pdf_write(path).queue()[0].edit.source[0].id, "new-b")
  let (_, ambiguous) = update_pdf(
    requested,
    ctx,
    saved([a, b, { ..b, source: [{ id: "duplicate", text: b.text, }], }]),
  )
  assert_eq(ambiguous.pdf_recovery[path].map(d => d.text), ["Beta!"])
  assert_eq(ambiguous.pdf_write(path), Idle)
  let closed_ctx = { ..ctx, active_file: None, open_files: [], }
  let (_, closed) = close_document(
    test_emit(),
    requested,
    closed_ctx,
    path,
    next=None,
    was_active=true,
  )
  // Reopening the same path before the reply should not resurrect edit mode.
  let reopened = { ..closed, docs: fixture.docs, }
  let (_, refreshed) = update_pdf(reopened, ctx, saved([a, b]))
  assert_false(pdf_in(refreshed, path).edit_mode)
  let (_, second) = update_pdf(closed, closed_ctx, saved([a, b]))
  guard second.pdf_write(path) is Saving(8, [{ edit, .. }], ..) else {
    fail("missing second save")
  }
  assert_eq(edit.expected_sig, "pdf:2")
  let (_, restoring) = update_pdf(
    second,
    closed_ctx,
    finish(
      "pdf:2",
      8,
      PdfTextSaved(data_base64=@base64.encode(b"%PDF-3"), sig="pdf:3", lines=[
        a, b,
      ]),
    ),
  )
  // Closing the tab must not drop the undo or resolve it against the first save.
  assert_true(restoring.pdf_write(path) is Restoring(9, PdfHistoryUndo, ..))
  assert_eq(
    restoring.pdf_jobs[path].baseline.undo_stack.last(),
    Some((1, b"%PDF-2")),
  )
  let (_, done) = update_pdf(
    restoring,
    closed_ctx,
    finish(
      "pdf:3",
      9,
      PdfTextSaved(data_base64=@base64.encode(b"%PDF-2"), sig="pdf:4", lines=[
        a, b,
      ]),
    ),
  )
  assert_false(done.docs.contains(path))
  assert_false(done.pdf_jobs.contains(path))
}

///|
test "PDF inspection cannot advance the signature without the matching file bytes" {
  let (state, ctx, path, document) = pdf_fixture()
  let (_, ready) = apply_pdf_event(
    state, path, document, "{\"status\":\"ready\",\"pages\":2}",
  )
  let (_, editing) = update_pdf(ready, ctx, PdfEditModeToggled)
  let (_, checking) = update_pdf(
    dispatch=test_emit(),
    editing,
    ctx,
    PdfTextLinesLoaded(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      result=Ok(PdfTextLines(sig="external", lines=[])),
    ),
  )
  assert_true(checking.docs[path].state is TabPdf(sig="pdf:1", ..))
  assert_false(pdf_in(checking, path).text_lines is PdfTextLinesReady(_))
}

///|
test "remount releases a PDF inspection owned by the old generation" {
  let (state, ctx, path, document) = pdf_fixture()
  let (_, ready) = apply_pdf_event(
    state, path, document, "{\"status\":\"ready\",\"pages\":2}",
  )
  let (_, editing) = update_pdf(ready, ctx, PdfEditModeToggled)
  let mounted = editing.docs[path].prepare_pdf_runtime(8)
  guard mounted.state is TabPdf(document=next, ..) else { fail("missing PDF") }
  assert_true(next.text_lines is PdfTextLinesIdle)
  assert_true(next.edit_mode)
}

///|
test "PDF recovery distinguishes deletion, absence and identical edits on different targets" {
  let (state, _, path, _) = pdf_fixture()
  let a : PdfDraft = { page: 1, line_id: "a", original: "same", text: "", }
  let b = { ..a, line_id: "b", }
  let next = state
    .keep_pdf_draft(path, None)
    .keep_pdf_draft(path, Some(a))
    .keep_pdf_draft(path, Some(b))
  assert_eq(next.pdf_recovery[path].map(d => d.line_id), ["a", "b"])
  assert_eq(next.pdf_recovery[path][0].text, "")
}
