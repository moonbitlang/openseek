///|
fn model_with_loaded_preview(
  base : Model,
  relative_path : String,
  content~ : String = "fn demo() { demo }",
  sig~ : String = "v1",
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
    state: @fileeditor.TabLoaded(content~, sig~),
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
test "Web console lets browser native Find handle DOM surfaces while intercepting virtualized editors" {
  let dispatch = test_dispatch()
  let web_base = { ..test_model(), is_desktop: false, }

  // Transcript-only on Web passes through to the browser's own Find bar.
  let (intercept_chat, cmd_chat) = web_base.shortcut_find_decision(dispatch)
  assert_false(intercept_chat)
  assert_true(cmd_chat is None)

  // Virtualized code viewer on Web IS intercepted by the in-app editor Find bar.
  let (web_with_code, uri) = model_with_loaded_preview(web_base, "main.mbt")
  last_reading_pane.val = PreviewPane
  let (intercept_code, cmd_code) = web_with_code.shortcut_find_decision(
    dispatch,
  )
  assert_true(intercept_code)
  assert_true(cmd_code is Some(_))

  let (_, opened_code) = update(dispatch, FindRequested, web_with_code)
  assert_true(
    opened_code.page_find
    is Some(
      {
        pane: PreviewPane,
        backend: EditorCode,
        document_name: Some("main.mbt"),
        ..
      },
    ),
  )

  // Rendered Markdown on Web passes through to browser Find and dismisses any
  // previously open virtualized-editor Find bar.
  let (web_with_md, _) = model_with_loaded_preview(opened_code, "README.md")
  let _ = uri
  last_reading_pane.val = PreviewPane
  let (intercept_md, cmd_md) = web_with_md.shortcut_find_decision(dispatch)
  assert_false(intercept_md)
  assert_true(cmd_md is Some(_))
}

///|
test "Desktop routes between EditorCode and ProtonPage with explicit scope labels and auto-dismiss" {
  let dispatch = test_dispatch()
  let desktop_base = { ..test_model(), is_desktop: true, }

  // Transcript-only on Desktop uses Proton native find_in_page without opening ExplorerSearch.
  let (_, chat_find) = update(dispatch, FindRequested, desktop_base)
  assert_false(chat_find.right_panel_open)
  assert_true(
    chat_find.page_find
    is Some(
      { pane: TranscriptPane, backend: ProtonPage, document_name: None, .. },
    ),
  )
  assert_eq(
    page_find_placeholder(SimplifiedChinese, None),
    "在对话中查找",
  )

  // Opening a code file routes Cmd/Ctrl+F to EditorCode with filename placeholder.
  let (with_code, uri) = model_with_loaded_preview(desktop_base, "main.mbt")
  last_reading_pane.val = PreviewPane
  let (_, code_find) = update(dispatch, FindRequested, with_code)
  assert_true(
    code_find.page_find
    is Some(
      {
        pane: PreviewPane,
        backend: EditorCode,
        document_name: Some("main.mbt"),
        revision: "v1",
        ..
      },
    ),
  )
  assert_eq(
    page_find_placeholder(SimplifiedChinese, Some("main.mbt")),
    "在 main.mbt 中查找",
  )

  // Disk reload updates the session's revision so editor decorations refresh silently.
  let docs_v2 = code_find.file_panel.docs.copy()
  docs_v2[uri] = {
    name: "main.mbt",
    state: @fileeditor.TabLoaded(content="fn demo() { demo + demo }", sig="v2"),
    review: None,
    stale: false,
  }
  let (_, reloaded) = reconcile_page_find(code_find, {
    ..code_find,
    file_panel: { ..code_find.file_panel, docs: docs_v2, },
  })
  assert_true(reloaded.page_find is Some({ revision: "v2", .. }))

  // Clicking Transcript in split view switches to ProtonPage on Transcript.
  last_reading_pane.val = TranscriptPane
  let (_, split_chat_find) = update(dispatch, FindRequested, reloaded)
  assert_true(
    split_chat_find.page_find
    is Some({ pane: TranscriptPane, backend: ProtonPage, .. }),
  )

  // Closing right panel, opening Settings modal, or maximizing terminal dismisses Find.
  let (_, closed_panel) = update(dispatch, CloseRightPanel, reloaded)
  assert_true(closed_panel.page_find is None)

  let (_, modal_opened) = update(dispatch, OpenSetup, split_chat_find)
  assert_true(modal_opened.page_find is None)

  let (_, term_opened) = update(dispatch, ToggleTerminal, split_chat_find)
  let (_, term_max) = update(
    dispatch,
    TerminalPanelAction(@terminal.ToggleMaximized),
    term_opened,
  )
  assert_true(term_max.page_find is None)

  // Ready PDF delegates to toolbar find input instead of opening floating Find bar.
  let pdf_docs = with_code.file_panel.docs.copy()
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
    ..split_chat_find,
    file_panel: { ..with_code.file_panel, docs: pdf_docs, },
  }
  last_reading_pane.val = PreviewPane
  let (_, pdf_find) = update(dispatch, FindRequested, with_pdf)
  assert_true(pdf_find.page_find is None)
}

///|
test "resolve_proton_find_result subtracts and skips the trailing find-input self-match" {
  // Only the find input itself matched (matches == 1) -> 0 real matches, clear highlight.
  assert_true(
    resolve_proton_find_result(
      {
        request_id: 1,
        active_match_ordinal: 1,
        matches: 1,
        final_update: true,
      },
      already_skipped=false,
    )
    is ClearSelfOnly,
  )

  // 3 real matches + 1 trailing input self-match (matches == 4):
  // Ordinals 1..3 report (1..3, 3); ordinal 4 triggers one automatic wrap-skip.
  assert_true(
    resolve_proton_find_result(
      {
        request_id: 2,
        active_match_ordinal: 2,
        matches: 4,
        final_update: true,
      },
      already_skipped=false,
    )
    is Settled(current=2, total=3),
  )
  assert_true(
    resolve_proton_find_result(
      {
        request_id: 2,
        active_match_ordinal: 4,
        matches: 4,
        final_update: true,
      },
      already_skipped=false,
    )
    is SkipTrailingSelf,
  )
}
