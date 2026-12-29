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
fn pdf_watcher_read(
  ctx : Ctx,
  path : @common.Uri,
  bytes : Bytes,
  sig : String,
) -> Msg {
  FileLoaded(
    owner=ctx.owner,
    epoch=0,
    path~,
    name="report.pdf",
    file=Office(
      data_base64=@base64.encode(bytes),
      media_type="application/pdf",
      sig~,
    ),
    file_link_generation=None,
    review_generation=None,
    range=None,
    annotation=None,
  )
}

///|
test "a remounted PDF can become ready before metadata revalidation finishes" {
  let (state, ctx, path, document) = pdf_fixture()
  state.docs[path] = { ..state.docs[path], stale: true, }
  let (_, painted) = update_pdf(
    state,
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
  let (_, blocked) = update_pdf(painted, ctx, PdfEditModeToggled)
  assert_false(blocked.is_pdf_text_editing(ctx))
  assert_false(
    painted.accepts_pdf_callback(ctx, ctx.owner, 0, path, "pdf:1", 7),
  )
  let (_, fresh) = update(
    test_emit(),
    pdf_watcher_read(ctx, path, document.bytes, "pdf:2"),
    painted,
    ctx,
  )
  assert_true(pdf_in(fresh, path).status is PdfReady)
  let (_, editing) = update_pdf(fresh, ctx, PdfEditModeToggled)
  assert_true(editing.is_pdf_text_editing(ctx))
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
    2, "p2:s0:o3-3:l0", "Second page selection", 72.0, 705.5, 274.34, 728.62,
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
      block_id: "p2:s0:o3-3:l0",
      segments: ["Second page edited"],
    }),
  )
  assert_eq(saving.pdf_write(path).queue()[0].edit.block_id, "p2:s0:o3-3:l0")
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
    during_save_stat.pdf_write(path).queue()[0].edit.block_id,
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
      result=Err(PdfEditConflict),
    ),
  )
  assert_eq(conflicted.pdf_write(path), Idle)
  assert_true(conflicted.is_pdf_text_editing(ctx))
  assert_true(conflicted.error is Some(PdfEditConflict))
  assert_eq(conflicted.pdf_edit_updates, [])
  // Successful save keeps status == PdfReady (no full-screen loading flash),
  // advances sig + generation, pushes undo_stack, and preserves page=2 and edit_mode=true
  let second_line = pdf_test_line(
    2, "p2:s0:o5-5:l1", "PDF attachments retain source references", 72.0, 676.8,
    280.0, 691.5,
  )
  let updated_line = { ..sample_line, text: "Second page edited", }
  let orig_bytes = document.bytes
  let new_pdf = b"%PDF-1.7 edited"
  let saved_reply = (
    sig : String,
    generation : Int32,
    bytes : Bytes,
    next : String,
    line : @protocol.PdfEditableLine,
  ) => {
    Msg::PdfTextEditFinished(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig~,
      generation~,
      page=2,
      result=host_pdf_result(
        PdfTextSaved(
          data_base64=@base64.encode(bytes),
          sig=next,
          lines=[line, second_line],
          typst_sync=NoTypstSource,
        ),
      ),
    )
  }
  let (_, saved) = update_pdf(
    saving,
    ctx,
    saved_reply("pdf:1", 7, new_pdf, "pdf:2", updated_line),
  )
  assert_true(saved.error is None)
  let (saved, edits) = saved.take_pdf_edit_updates()
  assert_eq(edits.length(), 1)
  guard edits[0].1 is Pending(edit) else { fail("expected pending edit") }
  assert_eq(edit.pdf, "report.pdf")
  assert_eq(edit.page, 2)
  assert_eq(edit.block_id, Some(sample_line.block_id))
  assert_eq(edit.typst_sources, [])
  assert_eq(edit.original, sample_line.text)
  assert_eq(edit.updated, updated_line.text)
  guard saved.docs.get(path)
    is Some({ state: TabPdf(document=after, sig~), .. }) else {
    fail("expected updated TabPdf")
  }
  assert_eq(sig, "pdf:2")
  assert_eq(after.bytes, new_pdf)
  let expected_entry : PdfHistoryEntry = {
    edit,
    bytes: orig_bytes,
    typst_patches: [],
  }
  assert_eq(after.undo_stack, [expected_entry])
  assert_eq(after.redo_stack, [])
  assert_true(after.status is PdfReady)
  assert_eq(after.generation, 8)
  assert_eq(after.page, 2)
  assert_true(after.edit_mode)
  assert_eq(after.text_lines, PdfTextLinesReady([updated_line, second_line]))
  // Undo (`PdfEditUndoRequested`) restores `orig_bytes` and shifts `new_pdf` to `redo_stack`,
  // and Redo (`PdfEditRedoRequested`) reapplies `new_pdf`!
  let (_, undoing) = update_pdf(saved, ctx, PdfEditUndoRequested)
  assert_eq(undoing.pdf_write(path), Restoring(PdfHistoryUndo, after=[]))
  let (_, undone) = update_pdf(
    undoing,
    ctx,
    saved_reply("pdf:2", 8, orig_bytes, "pdf:3", sample_line),
  )
  let (undone, inverse) = undone.take_pdf_edit_updates()
  assert_eq(inverse.length(), 1)
  assert_eq(inverse[0].1.apply([edit]), [])
  assert_eq(pdf_in(undone, path).bytes, orig_bytes)
  assert_eq(pdf_in(undone, path).undo_stack, [])
  assert_eq(pdf_in(undone, path).redo_stack, [
    { ..expected_entry, bytes: new_pdf, },
  ])
  let (_, redoing) = update_pdf(undone, ctx, PdfEditRedoRequested)
  assert_eq(redoing.pdf_write(path), Restoring(PdfHistoryRedo, after=[]))
  // A second redo has no target here. The following undo must still run.
  let (_, twice) = update_pdf(redoing, ctx, PdfEditRedoRequested)
  let (_, reverse) = update_pdf(twice, ctx, PdfEditUndoRequested)
  let (_, reversing) = update_pdf(
    reverse,
    ctx,
    saved_reply("pdf:3", 9, new_pdf, "pdf:2", updated_line),
  )
  assert_eq(reversing.pdf_write(path), Restoring(PdfHistoryUndo, after=[]))
  let (_, redone) = update_pdf(
    redoing,
    ctx,
    saved_reply("pdf:3", 9, new_pdf, "pdf:2", updated_line),
  )
  assert_eq(redone.pdf_edit_updates, edits)
  assert_eq(pdf_in(redone, path).bytes, new_pdf)
  assert_eq(pdf_in(redone, path).undo_stack, [expected_entry])
  assert_eq(pdf_in(redone, path).redo_stack, [])
  // An in-flight watcher FileLoaded returning the same sig ("pdf:2") must be
  // deduplicated without resetting edit_mode, text_lines, or generation
  let (_, after_dup_read) = update(
    test_emit(),
    pdf_watcher_read(ctx, path, new_pdf, "pdf:2"),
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
      block_id: "p2:s0:o5-5:l1",
      segments: ["PDF attachments edited twice"],
    }),
  )
  assert_eq(
    saving_second.pdf_write(path).queue()[0].edit.block_id,
    "p2:s0:o5-5:l1",
  )
}

///|
test "steady-state PDF runtime events during edit mode do not remount or raise selection errors" {
  let (fixture, ctx, path, document) = pdf_fixture()
  let sample_line = pdf_test_line(
    1, "p1:s0:o3-3:l0", "Editable line", 72, 700, 240, 716,
  )
  let state = fixture.with_pdf_document(path, {
    ..document,
    status: PdfReady,
    pages: Some(2),
    edit_mode: true,
    text_lines: PdfTextLinesReady([sample_line]),
  })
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
  let line1 = pdf_test_line(1, "p1:s0:o3-3:l0", "Line one", 72, 700, 240, 716)
  let ready = fixture.with_pdf_document(path, {
    ..document,
    status: PdfReady,
    pages: Some(2),
    edit_mode: true,
    text_lines: PdfTextLinesReady([line1]),
  })
  // 1. User commits Edit #1 (write is Some(_), RPC in flight)
  let (_, saving1) = update_pdf(
    dispatch=test_emit(),
    ready,
    ctx,
    PdfTextEditCommitted(owner=ctx.owner, epoch=0, path~, generation=7, edit={
      path: path.path,
      expected_sig: "pdf:1",
      page: 1,
      block_id: "p1:s0:o3-3:l0",
      segments: ["Line one edited"],
    }),
  )
  assert_eq(saving1.pdf_write(path).queue()[0].edit.block_id, "p1:s0:o3-3:l0")
  // While Edit #1 is in flight, an earlier watcher FileLoaded arrives with
  // drifted metadata sig ("pdf:1:xattr"); it must NOT clobber write or generation!
  let (_, during_save) = update(
    test_emit(),
    pdf_watcher_read(ctx, path, document.bytes, "pdf:1:xattr"),
    saving1,
    ctx,
  )
  assert_eq(
    during_save.pdf_write(path).queue()[0].edit.block_id,
    "p1:s0:o3-3:l0",
  )
  assert_eq(pdf_in(during_save, path).generation, 7)
  // Edit #1 finishes and must be accepted cleanly (not dropped!)
  let bytes_v2 = b"%PDF-1.7 v2"
  let line1_v2 = { ..line1, text: "Line one edited", }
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
      result=host_pdf_result(
        PdfTextSaved(
          data_base64=@base64.encode(bytes_v2),
          sig="pdf:2",
          lines=[line1_v2],
          typst_sync=NoTypstSource,
        ),
      ),
    ),
  )
  assert_eq(pdf_in(saved1, path).bytes, bytes_v2)
  assert_eq(pdf_in(saved1, path).generation, 8)
  // 2. Out-of-order stale FileLoaded carrying superseded historical sig "pdf:1"
  //    arrives AFTER Edit #1 moved the tab to "pdf:2": must NOT roll backwards!
  let (_, after_stale_read) = update(
    test_emit(),
    pdf_watcher_read(ctx, path, document.bytes, "pdf:1"),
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
    pdf_watcher_read(ctx, path, bytes_v2, "pdf:2:icloud"),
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
      block_id: "p1:s0:o3-3:l0",
      segments: ["Line one edited twice"],
    }),
  )
  assert_eq(saving2.pdf_write(path).queue()[0].edit.block_id, "p1:s0:o3-3:l0")
}

///|
fn pdf_test_line(
  page : Int32,
  line_id : String,
  text : String,
  min_x : Double,
  min_y : Double,
  max_x : Double,
  max_y : Double,
) -> @protocol.PdfEditableLine {
  {
    page,
    block_id: line_id,
    bounds: (min_x, min_y, max_x, max_y),
    text,
    spans: [],
    editable: true,
  }
}

///|
test "background PDF saves survive tab close and stop on a failed or ambiguous write" {
  let (fixture, ctx, path, document) = pdf_fixture()
  let a = pdf_test_line(1, "a", "Alpha", 10, 20, 50, 35)
  let b = pdf_test_line(1, "b", "Beta", 10, 40, 50, 55)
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
      block_id: l.block_id,
      segments: [l.text + "!"],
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
      result=host_pdf_result(reply),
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
  let (_, once) = update_pdf(both, ctx, PdfEditUndoRequested)
  let (_, requested) = update_pdf(once, ctx, PdfEditUndoRequested)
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
      PdfTextSaved(
        data_base64=@base64.encode(b"%PDF-2"),
        sig="pdf:2",
        lines~,
        typst_sync=NoTypstSource,
      ),
    )
  }
  let (_, retry) = update_pdf(conflict, ctx, commit(a))
  let (_, resolved) = update_pdf(retry, ctx, saved([a, b]))
  assert_eq(resolved.pdf_recovery[path].map(d => d.text), ["Beta!"])
  let (_, renumbered) = update_pdf(
    both,
    ctx,
    saved([a, { ..b, block_id: "new-b", }]),
  )
  assert_eq(
    renumbered.pdf_write(path).queue()[0].id,
    both.pdf_write(path).queue()[1].id,
  )
  assert_eq(renumbered.pdf_write(path).queue()[0].edit.block_id, "new-b")
  let (_, ambiguous) = update_pdf(
    requested,
    ctx,
    saved([a, b, { ..b, block_id: "duplicate", }]),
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
  guard second.pdf_write(path) is Saving([{ edit, .. }], ..) else {
    fail("missing second save")
  }
  assert_eq(edit.expected_sig, "pdf:2")
  let (_, restoring) = update_pdf(
    second,
    closed_ctx,
    finish(
      "pdf:2",
      8,
      PdfTextSaved(
        data_base64=@base64.encode(b"%PDF-3"),
        sig="pdf:3",
        lines=[a, b],
        typst_sync=NoTypstSource,
      ),
    ),
  )
  // Closing the tab must not drop the undo or resolve it against the first save.
  assert_true(restoring.pdf_write(path) is Restoring(PdfHistoryUndo, ..))
  assert_eq(
    restoring.pdf_jobs[path].baseline.undo_stack
    .last()
    .map(e => (e.edit.page, e.bytes)),
    Some((1, b"%PDF-2")),
  )
  let (_, again) = update_pdf(
    restoring,
    closed_ctx,
    finish(
      "pdf:3",
      9,
      PdfTextSaved(
        data_base64=@base64.encode(b"%PDF-2"),
        sig="pdf:4",
        lines=[a, b],
        typst_sync=NoTypstSource,
      ),
    ),
  )
  assert_true(again.pdf_write(path) is Restoring(PdfHistoryUndo, ..))
  let (_, done) = update_pdf(
    again,
    closed_ctx,
    finish(
      "pdf:4",
      10,
      PdfTextSaved(
        data_base64=@base64.encode(document.bytes),
        sig="pdf:5",
        lines=[a, b],
        typst_sync=NoTypstSource,
      ),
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

///|
fn apply_pdf_event(
  locale~ : @i18n.Locale = English,
  state : State,
  path : @common.Uri,
  document : PdfDocument,
  raw : String,
) -> (@cmd.Cmd, State) {
  let event = @json.parse(raw) catch { _ => return (@cmd.none, state) }
  apply_pdf_event_json(locale~, state, path, document, event)
}

///|
test "pdf stylesheet-ready mounts only the still-current loading generation" {
  let (state, ctx, path, document) = pdf_fixture()
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  // Stale generation is ignored and returns no command.
  let (stale_cmd, stale_next) = update_pdf(
    dispatch=emit,
    state,
    ctx,
    PdfStateChanged(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=6,
      event="{\"status\":\"stylesheet-ready\"}",
    ),
  )
  assert_true(physical_equal(stale_cmd, @cmd.none))
  assert_true(pdf_in(stale_next, path).status is PdfLoading)
  // Already-ready generation does not remount on a duplicate stylesheet-ready.
  let ready_state = state.with_pdf_document(path, {
    ..document,
    status: PdfReady,
  })
  let (ready_cmd, _) = update_pdf(
    dispatch=emit,
    ready_state,
    ctx,
    PdfStateChanged(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      event="{\"status\":\"stylesheet-ready\"}",
    ),
  )
  assert_true(physical_equal(ready_cmd, @cmd.none))
  // Matching PdfLoading generation stays in PdfLoading and schedules the
  // runtime mount command.
  let (mounted_cmd, mounted_next) = update_pdf(
    dispatch=emit,
    state,
    ctx,
    PdfStateChanged(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      event="{\"status\":\"stylesheet-ready\"}",
    ),
  )
  assert_false(physical_equal(mounted_cmd, @cmd.none))
  assert_true(pdf_in(mounted_next, path).status is PdfLoading)
  // Stylesheet load failure routes into PdfFailed for the current generation.
  let (_, failed) = update_pdf(
    dispatch=emit,
    state,
    ctx,
    PdfStateChanged(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      event="{\"status\":\"error\",\"message\":\"failed to load stylesheet\"}",
    ),
  )
  assert_true(pdf_in(failed, path).status is PdfFailed(_))
}

///|
fn pdf_title_save_fixture() -> (
  State,
  Ctx,
  @common.Uri,
  PdfDocument,
  @protocol.PdfEditableLine,
) raise {
  let (state, ctx, path, document) = pdf_fixture()
  let (_, ready) = apply_pdf_event(
    state, path, document, "{\"status\":\"ready\",\"pages\":1}",
  )
  let (_, editing) = update_pdf(ready, ctx, PdfEditModeToggled)
  let line = pdf_test_line(
    1, "p1:s0:o1-1:l0", "Dynamic title", 72.0, 705.5, 220.0, 728.0,
  )
  let (_, loaded) = update_pdf(
    editing,
    ctx,
    PdfTextLinesLoaded(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      result=Ok(PdfTextLines(sig="pdf:1", lines=[line])),
    ),
  )
  let (_, saving) = update_pdf(
    loaded,
    ctx,
    PdfTextEditCommitted(owner=ctx.owner, epoch=0, path~, generation=7, edit={
      path: path.path,
      expected_sig: "pdf:1",
      page: 1,
      block_id: line.block_id,
      segments: ["Manual PDF title"],
    }),
  )
  (saving, ctx, path, document, line)
}

///|
test "a successful Typst redo settles only the failed undo for the same block" {
  let (saving, _, path, document, _) = pdf_title_save_fixture()
  let new_pdf = b"%PDF-1.7 synced"
  let write = saving.pdf_write(path)
  let patches : Array[@protocol.PdfTypstFilePatch] = [
    {
      path: "/project/report.typ",
      source_file: "report.typ",
      before_sha256: "before",
      after_sha256: "after",
      hunks: [],
    },
  ]
  let (synced, _, pending) = document.history_after_write(
    write,
    new_pdf,
    TypstSynced(patches~),
    "report.pdf",
  )
  assert_eq(synced[0].typst_patches, patches)
  assert_eq(pending.unwrap().apply([]), [])
  let (undo, redo, fallback) = {
    ..document,
    bytes: new_pdf,
    undo_stack: synced,
  }.history_after_write(
    Restoring(PdfHistoryUndo, after=[]),
    document.bytes,
    TypstFallback(source_files=["report.typ"]),
    "report.pdf",
  )
  let (_, _, replay) = { ..document, undo_stack: undo, redo_stack: redo, }.history_after_write(
    Restoring(PdfHistoryRedo, after=[]),
    new_pdf,
    TypstSynced(patches~),
    "report.pdf",
  )
  guard fallback is Some(Pending(inverse)) else {
    fail("expected undo to need source sync")
  }
  let other = { ..inverse, block_id: Some("other"), }
  let edits = [inverse, other]
  assert_eq(replay.unwrap().apply(edits), [other])
  let (_, _, unchanged) = document.history_after_write(
    write,
    document.bytes,
    NoTypstSource,
    "report.pdf",
  )
  assert_eq(unchanged, None)
}

///|
test "TypstFallback PDF edits queue implicit manual edits and emit inverse transitions on undo" {
  let (saving, ctx, path, document, line) = pdf_title_save_fixture()
  let updated_line = { ..line, text: "Manual PDF title", }
  let new_pdf = b"%PDF-1.7 fallback-edited"
  let (_, saved) = update_pdf(
    saving,
    ctx,
    PdfTextEditFinished(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      page=1,
      result=host_pdf_result(
        PdfTextSaved(
          data_base64=@base64.encode(new_pdf),
          sig="pdf:2",
          lines=[updated_line],
          typst_sync=TypstFallback(source_files=["report.typ"]),
        ),
      ),
    ),
  )
  let (drained, outbox1) = saved.take_pdf_edit_updates()
  assert_eq(outbox1.length(), 1)
  assert_eq(
    outbox1[0].1,
    Pending({
      pdf: "report.pdf",
      typst_sources: ["report.typ"],
      block_id: Some(line.block_id),
      page: 1,
      original: "Dynamic title",
      updated: "Manual PDF title",
    }),
  )
  // Undo emits the inverse transition so unsent edits cancel out cleanly.
  let (_, undoing) = update_pdf(drained, ctx, PdfEditUndoRequested)
  let (_, undone) = update_pdf(
    undoing,
    ctx,
    PdfTextEditFinished(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:2",
      generation=8,
      page=1,
      result=host_pdf_result(
        PdfTextSaved(
          data_base64=@base64.encode(document.bytes),
          sig="pdf:3",
          lines=[line],
          typst_sync=NoTypstSource,
        ),
      ),
    ),
  )
  let (_, outbox2) = undone.take_pdf_edit_updates()
  assert_eq(outbox2.length(), 1)
  let composed = outbox2[0].1.apply(outbox1[0].1.apply([]))
  assert_eq(composed, [])
}

///|
test "PdfDocument equality preserves value semantics while short-circuiting shared bytes" {
  let shared = Bytes::from_array([b'%', b'P', b'D', b'F'])
  let copy = Bytes::from_array([b'%', b'P', b'D', b'F'])
  let other = Bytes::from_array([b'%', b'P', b'D', b'X'])
  let entry_shared : PdfHistoryEntry = {
    edit: {
      pdf: "report.pdf",
      page: 1,
      block_id: Some("a"),
      original: "a",
      updated: "b",
      typst_sources: [],
    },
    bytes: shared,
    typst_patches: [],
  }
  let entry_copy : PdfHistoryEntry = { ..entry_shared, bytes: copy, }
  let entry_other : PdfHistoryEntry = { ..entry_shared, bytes: other, }
  let base : PdfDocument = {
    bytes: shared,
    generation: 1,
    status: PdfReady,
    page: 1,
    pages: Some(3),
    rotation: 0,
    search: None,
    outline: [],
    password: "",
    edit_mode: false,
    text_lines: PdfTextLinesIdle,
    known_sigs: ["sig:1"],
    undo_stack: [entry_shared],
    redo_stack: [],
  }
  let same_ref = { ..base, }
  let same_value = { ..base, bytes: copy, undo_stack: [entry_copy], }
  let diff_bytes = { ..base, bytes: other, }
  let diff_history = { ..base, undo_stack: [entry_other], }
  let diff_page = { ..base, page: 2, }
  assert_true(base == same_ref)
  assert_true(base == same_value)
  assert_false(base == diff_bytes)
  assert_false(base == diff_history)
  assert_false(base == diff_page)
}

///|
test "redundant zoom updates short-circuit without reallocating state" {
  let (state, ctx, path, document) = pdf_fixture()
  let state = state.with_pdf_document(path, {
    ..document,
    status: PdfReady,
    pages: Some(2),
  })
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (cmd1, zoomed) = update(emit, OfficeZoomChanged("125"), state, ctx)
  assert_false(physical_equal(cmd1, @cmd.none))
  assert_eq(zoomed.office_zoom, 125)
  // Repeating the same manual zoom is a pure no-op returning the same State ref.
  let (cmd2, same_zoom) = update(emit, OfficeZoomChanged("125"), zoomed, ctx)
  assert_true(physical_equal(cmd2, @cmd.none))
  assert_true(physical_equal(same_zoom, zoomed))
  // Matching PDF scale event is also a no-op returning the same State ref.
  let (cmd3, same_scale) = update_pdf(
    dispatch=emit,
    zoomed,
    ctx,
    PdfStateChanged(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      event="{\"status\":\"scale\",\"zoom\":125}",
    ),
  )
  assert_true(physical_equal(cmd3, @cmd.none))
  assert_true(physical_equal(same_scale, zoomed))
  // Resetting to 100% while fit-width is active at 100% must NOT short-circuit:
  // it must clear fit_width and still emit a visual refresh.
  let (_, fit_state) = update_pdf(
    dispatch=emit,
    state,
    ctx,
    PdfStateChanged(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      event="{\"status\":\"scale\",\"zoom\":100}",
    ),
  )
  assert_true(
    office_zoom_preference(fit_state, path, @office_viewer.Pdf).fit_width,
  )
  let (cmd4, manual_100) = update(
    emit,
    OfficeZoomChanged("100"),
    fit_state,
    ctx,
  )
  assert_false(physical_equal(cmd4, @cmd.none))
  assert_false(
    office_zoom_preference(manual_100, path, @office_viewer.Pdf).fit_width,
  )
  // Steady-state sync preserves State reference identity so right_panel Input
  // equality short-circuits without deep-comparing State fields.
  let (synced1, _) = sync(emit, manual_100, ctx)
  let (synced2, _) = sync(emit, synced1, ctx)
  assert_true(physical_equal(synced2, synced1))
}

///|
test "OfficeWidthFitted short-circuits when fitted zoom is unchanged" {
  let (state, ctx, _) = excel_copy_state()
  let path = ctx.active_file.unwrap()
  let phone = { ..ctx, narrow: true, }
  let fit = OfficeWidthFitted(
    phone.owner,
    state.surface_epoch(phone.owner),
    path,
    60,
  )
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (_, fitted) = update(emit, fit, state, phone)
  assert_eq(fitted.office_zoom_preferences[path].zoom, 60)
  let (cmd, repeated) = update(emit, fit, fitted, phone)
  assert_true(physical_equal(cmd, @cmd.none))
  assert_true(physical_equal(repeated, fitted))
}
