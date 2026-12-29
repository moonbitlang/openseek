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
test "Desktop and Web share scoped DOM find for chat/Markdown and TextModel find for virtualized editors" {
  let dispatch = test_dispatch()
  for is_desktop in [true, false] {
    let base = { ..test_model(), is_desktop, }

    // Transcript-only opens scoped DomContainer("transcript") without opening ExplorerSearch.
    let (intercept_chat, cmd_chat) = base.shortcut_find_decision(dispatch)
    assert_true(intercept_chat)
    assert_true(cmd_chat is Some(_))
    let (_, chat_find) = update(dispatch, FindRequested, base)
    assert_false(chat_find.right_panel_open)
    assert_true(
      chat_find.page_find
      is Some(
        {
          pane: TranscriptPane,
          backend: DomContainer("transcript"),
          document_name: None,
          ..
        },
      ),
    )
    assert_eq(
      page_find_placeholder(SimplifiedChinese, None),
      "在对话中查找",
    )

    // Code file routes Cmd/Ctrl+F to EditorCode with filename placeholder.
    let (with_code, uri) = model_with_loaded_preview(base, "main.mbt")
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
      state: @fileeditor.TabLoaded(
        content="fn demo() { demo + demo }",
        sig="v2",
      ),
      review: None,
      stale: false,
    }
    let (_, reloaded) = reconcile_page_find(code_find, {
      ..code_find,
      file_panel: { ..code_find.file_panel, docs: docs_v2, },
    })
    assert_true(reloaded.page_find is Some({ revision: "v2", .. }))

    // Rendered Markdown preview routes to DomContainer("markdown-viewer-host").
    let (with_md, _) = model_with_loaded_preview(base, "README.md")
    last_reading_pane.val = PreviewPane
    let (_, md_find) = update(dispatch, FindRequested, with_md)
    assert_true(
      md_find.page_find
      is Some(
        {
          pane: PreviewPane,
          backend: DomContainer("markdown-viewer-host"),
          document_name: Some("README.md"),
          ..
        },
      ),
    )

    // Clicking Transcript in split view switches to DomContainer("transcript").
    last_reading_pane.val = TranscriptPane
    let (_, split_chat_find) = update(dispatch, FindRequested, reloaded)
    assert_true(
      split_chat_find.page_find
      is Some({ pane: TranscriptPane, backend: DomContainer("transcript"), .. }),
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
}
