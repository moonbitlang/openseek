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
  let sample_line : @protocol.PdfEditableLine = {
    page: 2,
    line_id: "p2:s0:o3-3:l0",
    min_x: 72.0,
    min_y: 705.5,
    max_x: 274.34,
    max_y: 728.62,
    baseline_x: 72.0,
    baseline_y: 710.0,
    text: "Second page selection",
    font_size_user: 20.0,
    font_family: "Helvetica",
    is_serif: false,
    is_monospace: false,
    is_bold: false,
    is_italic: false,
    text_color: "#000000",
    editable: true,
  }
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
    PdfTextEditCommitted(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      page=2,
      line_id="p2:s0:o3-3:l0",
      expected_text="Second page selection",
      replacement_text="Second page edited",
    ),
  )
  assert_eq(pdf_in(saving, path).saving_line, Some("p2:s0:o3-3:l0"))
  // While saving_line is active, watcher StatsLoaded must not start a competing reload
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
  assert_eq(pdf_in(during_save_stat, path).saving_line, Some("p2:s0:o3-3:l0"))
  assert_true(during_save_stat.is_pdf_text_editing(ctx))
  // Conflict unlocks saving_line and reports PdfEditConflict without losing edit_mode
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
      result=Ok(PdfTextConflict(current_sig="pdf:external")),
    ),
  )
  assert_eq(pdf_in(conflicted, path).saving_line, None)
  assert_true(conflicted.is_pdf_text_editing(ctx))
  assert_true(conflicted.error is Some(PdfEditConflict))
  // Successful save keeps status == PdfReady (no full-screen loading flash),
  // advances sig + generation, and preserves page=2 and edit_mode=true
  let second_line : @protocol.PdfEditableLine = {
    page: 2,
    line_id: "p2:s0:o5-5:l1",
    min_x: 72.0,
    min_y: 676.8,
    max_x: 280.0,
    max_y: 691.5,
    baseline_x: 72.0,
    baseline_y: 680.0,
    text: "PDF attachments retain source references",
    font_size_user: 12.0,
    font_family: "Helvetica",
    is_serif: false,
    is_monospace: false,
    is_bold: false,
    is_italic: false,
    text_color: "#000000",
    editable: true,
  }
  let updated_line = { ..sample_line, text: "Second page edited", }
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
  assert_true(after.status is PdfReady)
  assert_eq(after.generation, 8)
  assert_eq(after.page, 2)
  assert_true(after.edit_mode)
  assert_eq(after.text_lines, PdfTextLinesReady([updated_line, second_line]))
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
    saved,
    ctx,
  )
  assert_true(after_dup_read.is_pdf_text_editing(ctx))
  assert_eq(pdf_in(after_dup_read, path).generation, 8)
  assert_eq(pdf_in(after_dup_read, path).page, 2)
  assert_eq(
    pdf_in(after_dup_read, path).text_lines,
    PdfTextLinesReady([updated_line, second_line]),
  )
  // Second consecutive edit commits and saves cleanly with the updated sig + generation
  let (_, saving_second) = update_pdf(
    after_dup_read,
    ctx,
    PdfTextEditCommitted(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:2",
      generation=8,
      page=2,
      line_id="p2:s0:o5-5:l1",
      expected_text="PDF attachments retain source references",
      replacement_text="PDF attachments edited twice",
    ),
  )
  assert_eq(pdf_in(saving_second, path).saving_line, Some("p2:s0:o5-5:l1"))
}

///|
test "steady-state PDF runtime events during edit mode do not remount or raise selection errors" {
  let (fixture, ctx, path, document) = pdf_fixture()
  let sample_line : @protocol.PdfEditableLine = {
    page: 1,
    line_id: "p1:s0:o3-3:l0",
    min_x: 72.0,
    min_y: 700.0,
    max_x: 240.0,
    max_y: 716.0,
    baseline_x: 72.0,
    baseline_y: 703.2,
    text: "Editable line",
    font_size_user: 12.0,
    font_family: "Helvetica",
    is_serif: false,
    is_monospace: false,
    is_bold: false,
    is_italic: false,
    text_color: "#000000",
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
    line_id: "p1:s0:o3-3:l0",
    min_x: 72.0,
    min_y: 700.0,
    max_x: 240.0,
    max_y: 716.0,
    baseline_x: 72.0,
    baseline_y: 703.2,
    text: "Line one",
    font_size_user: 12.0,
    font_family: "Helvetica",
    is_serif: false,
    is_monospace: false,
    is_bold: false,
    is_italic: false,
    text_color: "#000000",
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
  // 1. User commits Edit #1 (saving_line is Some(_), RPC in flight)
  let (_, saving1) = update_pdf(
    dispatch=test_emit(),
    ready,
    ctx,
    PdfTextEditCommitted(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:1",
      generation=7,
      page=1,
      line_id="p1:s0:o3-3:l0",
      expected_text="Line one",
      replacement_text="Line one edited",
    ),
  )
  assert_eq(pdf_in(saving1, path).saving_line, Some("p1:s0:o3-3:l0"))
  // While Edit #1 is in flight, an earlier watcher FileLoaded arrives with
  // drifted metadata sig ("pdf:1:xattr"); it must NOT clobber saving_line or generation!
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
  assert_eq(pdf_in(during_save, path).saving_line, Some("p1:s0:o3-3:l0"))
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
    PdfTextEditCommitted(
      owner=ctx.owner,
      epoch=0,
      path~,
      sig="pdf:2",
      generation=8,
      page=1,
      line_id="p1:s0:o3-3:l0",
      expected_text="Line one edited",
      replacement_text="Line one edited twice",
    ),
  )
  assert_eq(pdf_in(saving2, path).saving_line, Some("p1:s0:o3-3:l0"))
}
