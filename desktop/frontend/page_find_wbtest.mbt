///|
fn model_with_loaded_preview(
  base : Model,
  relative_path : String,
) -> (Model, @common.Uri) {
  let ctx = file_ctx(base)
  let uri = @common.Uri::from(
    scheme="openseek",
    authority="local",
    path="/work/" + relative_path,
  ) catch {
    _ => abort("invalid test uri")
  }
  let dock = @dock.open_file(base.dock_state_for(ctx.owner), uri)
  let docs = base.file_panel.docs.copy()
  docs[uri] = {
    name: relative_path,
    state: @fileeditor.TabLoaded(content="fn demo() { demo }", sig="v1"),
    review: None,
    stale: false,
  }
  let next = {
    ..base.with_dock_state_for(ctx.owner, dock),
    right_panel_open: true,
    file_panel: { ..base.file_panel, owner: Some(ctx.owner), docs, },
  }
  (next, uri)
}

///|
test "Cmd/Ctrl+F maps to FindRequested while Cmd/Ctrl+Shift+F keeps ExplorerSearch" {
  for is_apple in [true, false] {
    let find_event = settings_shortcut_event(
      "f", "KeyF", false, false, is_apple,
    )
    assert_true(
      app_shortcut_message(find_event, is_apple) is Some(FindRequested),
    )

    let repeated = settings_shortcut_event("f", "KeyF", false, true, is_apple)
    assert_true(app_shortcut_message(repeated, is_apple) is None)

    let global_search = settings_shortcut_event(
      "F", "KeyF", true, false, is_apple,
    )
    assert_true(
      app_shortcut_message(global_search, is_apple)
      is Some(ExplorerRequested(ExplorerSearch)),
    )
  }
}

///|
test "FindRequested searches Transcript when no preview document is open without opening ExplorerSearch" {
  let dispatch = test_dispatch()
  let base = test_model()
  assert_false(base.right_panel_open)
  assert_false(base.page_find.is_open())

  let (_, opened) = update(dispatch, FindRequested, base)
  assert_true(opened.page_find.is_open())
  assert_eq(opened.page_find.target(), @page_find.Transcript)
  assert_false(opened.right_panel_open)

  // Even when the right panel is open on ExplorerSearch (FilePicker tab, no active file),
  // Cmd/Ctrl+F still searches Transcript rather than failing.
  let (_, picker) = update(dispatch, ExplorerRequested(ExplorerSearch), base)
  assert_true(picker.right_panel_open)
  let (_, find_in_picker) = update(dispatch, FindRequested, picker)
  assert_true(find_in_picker.page_find.is_open())
  assert_eq(find_in_picker.page_find.target(), @page_find.Transcript)
}

///|
test "FindRequested routes between Preview and Transcript by active reading pane and auto-dismisses on scope or overlay transitions" {
  let dispatch = test_dispatch()
  let (with_file, uri) = model_with_loaded_preview(test_model(), "main.mbt")

  // Default reading pane prefers Preview when a searchable file is open.
  last_reading_pane.val = @page_find.Preview
  let (_, on_preview) = update(dispatch, FindRequested, with_file)
  assert_true(on_preview.page_find.is_open())
  assert_eq(on_preview.page_find.target(), @page_find.Preview)
  assert_eq(on_preview.page_find.scope(), "code:" + uri.to_string())

  // Query, count, step, and close lifecycle.
  let (_, queried) = update(
    dispatch,
    PageFind(@page_find.QueryChanged("demo")),
    on_preview,
  )
  let (_, counted) = update(
    dispatch,
    PageFind(
      @page_find.Counted(
        scope=queried.page_find.scope(),
        query="demo",
        current=1,
        total=2,
      ),
    ),
    queried,
  )
  assert_eq(counted.page_find.index(), 0)
  let (_, stepped) = update(dispatch, PageFind(@page_find.Step(false)), counted)
  assert_eq(stepped.page_find.index(), 1)

  // When the user clicks in Transcript in split view, Cmd/Ctrl+F re-targets Transcript
  // and carries the current query over cleanly.
  last_reading_pane.val = @page_find.Transcript
  let (_, on_transcript) = update(dispatch, FindRequested, stepped)
  assert_true(on_transcript.page_find.is_open())
  assert_eq(on_transcript.page_find.target(), @page_find.Transcript)
  assert_eq(on_transcript.page_find.query(), "demo")

  // When the right panel is expanded, Transcript is covered so Cmd/Ctrl+F falls back to Preview.
  let expanded = { ..on_transcript, right_panel_expanded: true, }
  let (_, expanded_after_close) = update(
    dispatch,
    PageFind(@page_find.Close),
    expanded,
  )
  assert_false(expanded_after_close.page_find.is_open())
  last_reading_pane.val = @page_find.Transcript
  let (_, forced_preview) = update(
    dispatch,
    FindRequested,
    expanded_after_close,
  )
  assert_true(forced_preview.page_find.is_open())
  assert_eq(forced_preview.page_find.target(), @page_find.Preview)

  // Closing the right panel while Preview Find is open auto-dismisses Find.
  let (_, panel_closed) = update(dispatch, CloseRightPanel, forced_preview)
  assert_false(panel_closed.page_find.is_open())

  // Opening a covering modal (e.g. Settings) while Transcript Find is open auto-dismisses Find.
  let (_, reopened_transcript) = update(dispatch, FindRequested, panel_closed)
  assert_true(reopened_transcript.page_find.is_open())
  let (_, modal_opened) = update(dispatch, OpenSetup, reopened_transcript)
  assert_false(modal_opened.page_find.is_open())

  // Maximized terminal covers both reading panes and blocks/dismisses page Find.
  let (_, term_opened) = update(dispatch, ToggleTerminal, reopened_transcript)
  let (_, term_max) = update(
    dispatch,
    TerminalPanelAction(@terminal.ToggleMaximized),
    term_opened,
  )
  assert_false(term_max.page_find.is_open())
  assert_false(term_max.can_trigger_find())

  // Ready PDF/Office tabs delegate Cmd/Ctrl+F to their existing toolbar find input
  // instead of opening a duplicate floating bar.
  let pdf_docs = with_file.file_panel.docs.copy()
  pdf_docs[uri] = {
    name: "guide.pdf",
    state: @fileeditor.TabPdf(
      document={
        bytes: b"",
        generation: 1,
        status: PdfReady,
        page: 1,
        pages: Some(1),
        rotation: 0,
        search: None,
        outline: [],
        password: "",
        edit_mode: false,
        text_lines: PdfTextLinesIdle,
        known_sigs: [],
        undo_stack: [],
        redo_stack: [],
      },
      sig="pdf1",
    ),
    review: None,
    stale: false,
  }
  let with_pdf = {
    ..with_file,
    page_find: reopened_transcript.page_find,
    file_panel: { ..with_file.file_panel, docs: pdf_docs, },
  }
  last_reading_pane.val = @page_find.Preview
  let (_, pdf_find) = update(dispatch, FindRequested, with_pdf)
  assert_false(pdf_find.page_find.is_open())
}
