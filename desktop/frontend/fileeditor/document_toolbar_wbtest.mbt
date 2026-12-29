///|
test "native document controls follow the rendered PDF, retain the header on password and tree drawer, and hide single-page paging" {
  let (state, ctx, path, document) = pdf_fixture()
  let phone = { ..ctx, narrow: true, }
  let loading = { ..state, tree_open: false, }
  let pending = @mobile_shell.Form::new()
  let fields = loading.document_toolbar(phone, English, pending).unwrap()
  assert_true(fields["loading"] is True)
  assert_true(pending.resolve("query", Some("Second")) is None)
  assert_true(pending.resolve("next", None) is None)
  let (_, locked) = apply_pdf_event(
    loading, path, document, "{\"status\":\"password\",\"incorrect\":false}",
  )
  let locked_form = @mobile_shell.Form::new()
  let locked_fields = locked
    .document_toolbar(phone, English, locked_form)
    .unwrap()
  assert_true(!(locked_fields.get("loading") is Some(True)))
  assert_true(locked_fields.get("zoom") is None)
  assert_true(locked_fields["search"] is Null)

  let (_, single_page) = apply_pdf_event(
    loading, path, document, "{\"status\":\"ready\",\"pages\":1}",
  )
  let single_fields = single_page
    .document_toolbar(phone, English, @mobile_shell.Form::new())
    .unwrap()
  assert_true(single_fields["paging"] is Null)

  let form = @mobile_shell.Form::new()
  let (_, ready) = apply_pdf_event(
    loading, path, document, "{\"status\":\"ready\",\"pages\":4}",
  )
  assert_true(ready.document_toolbar(phone, English, form) is Some(_))
  assert_true(form.resolve("previous", None) is None)
  assert_true(form.resolve("next", None) is Some(PdfPageChanged("2")))
  assert_true(
    form.resolve("query", Some("Second")) is Some(OfficeSearchChanged("Second")),
  )
  assert_true(form.resolve("nextMatch", None) is None)
  assert_true(form.resolve("fit", None) is Some(PdfFitWidth))
  assert_true(form.resolve("rotate", None) is Some(PdfRotated))
  assert_true(form.resolve("fitPage", None) is None)
  assert_true(form.resolve("invert", None) is None)

  let with_tree = { ..ready, tree_open: true, office_pages_open: true, }
  let tree_form = @mobile_shell.Form::new()
  let tree_fields = with_tree
    .document_toolbar(phone, English, tree_form)
    .unwrap()
  assert_true(tree_fields.get("pages") is None)
  assert_true(tree_fields.get("pagesOpen") is None)
  assert_true(tree_form.resolve("tree", None) is None)
  assert_true(tree_form.resolve("pages", None) is None)
}

///|
test "all narrow previews including binary and oversized notices retain the single-row native header" {
  let (state, ctx, path, _) = pdf_fixture()
  let phone = { ..ctx, narrow: true, }
  let panel = { ..state, tree_open: false, }
  for
    name in [
      "slides.pptx", "report.DOCX", "sheet.xlsx", "report.pdf", "source.mbt", "moonbit-intro.typ",
    ] {
    panel.docs[path] = { ..state.docs[path], name, state: TabLoading, }
    let controls = panel.document_toolbar(
      phone,
      English,
      @mobile_shell.Form::new(),
    )
    assert_true(controls is Some(fields) && fields["loading"] is True)
  }
  for notice_state in [TabBinary, TabOversized, TabDeleted] {
    panel.docs[path] = {
      ..state.docs[path],
      name: "data.bin",
      state: notice_state,
    }
    let notice_form = @mobile_shell.Form::new()
    let notice = panel.document_toolbar(phone, English, notice_form).unwrap()
    assert_true(!(notice.get("loading") is Some(True)))
    assert_true(notice.get("zoom") is None)
    assert_true(notice["search"] is Null)
    assert_true(notice["paging"] is Null)
  }
}

///|
test "Excel keeps sheet navigation in the document and uses Office search and zoom" {
  let (state, ctx, _) = excel_copy_state()
  let state = {
    ..state,
    tree_open: false,
    office_query: "Q1",
    office_search_match: Some((1, 2)),
  }
  let form = @mobile_shell.Form::new()
  let fields = state
    .document_toolbar({ ..ctx, narrow: true, }, English, form)
    .unwrap()
  assert_true(fields["paging"] is Null)
  assert_true(form.resolve("next", None) is None)
  assert_true(form.resolve("nextMatch", None) is Some(OfficeFind(false)))
  assert_true(form.resolve("fit", None) is Some(OfficeFitWidth))
}

///|
test "code and Markdown previews project native search, zoom, soft wrap, and section paging" {
  let (state, ctx, path, _) = pdf_fixture()
  let phone = { ..ctx, narrow: true, }
  let code_docs = state.docs.copy()
  code_docs[path] = {
    ..state.docs[path],
    name: "moonbit-intro.typ",
    state: TabLoaded(
      content="#let paper = rgb(\"#F3EFE5\")\n#let accent = rgb(\"#F05A28\")\n#place(top + left, paper)",
      sig="v1",
    ),
  }
  let code_state = {
    ..state,
    tree_open: false,
    docs: code_docs,
    text_query: "rgb",
  }
  let code_form = @mobile_shell.Form::new()
  let code_fields = code_state
    .document_toolbar(phone, English, code_form)
    .unwrap()
  assert_true(code_fields["fitWidth"] is True)
  assert_true(code_form.resolve("fit", None) is Some(MobileSoftWrapToggled))
  assert_true(code_form.resolve("zoomIn", None) is Some(TextZoomChanged("110")))
  assert_true(
    code_form.resolve("nextMatch", None) is Some(TextSearchStepped(false)),
  )
  assert_true(code_fields["search"] is { "count": String("1 / 2"), .. })

  let md_docs = state.docs.copy()
  md_docs[path] = {
    ..state.docs[path],
    name: "README.md",
    state: TabLoaded(
      content="# Overview\n\n```moonbit\n# not a heading\n```\n\n## Details\nBody",
      sig="md1",
    ),
  }
  let md_state = { ..state, tree_open: false, docs: md_docs, }
  let md_form = @mobile_shell.Form::new()
  let md_fields = md_state.document_toolbar(phone, English, md_form).unwrap()
  assert_true(
    md_fields["paging"]
    is { "current": Number(1, ..), "total": Number(2, ..), .. },
  )
  assert_true(
    md_form.resolve("next", None) is Some(MarkdownSectionChanged("2")),
  )
  assert_true(
    md_form.resolve("viewMode", None)
    is Some(MarkdownViewModeSelected(MarkdownSource)),
  )
}

///|
test "review and commit history diffs default to inline layout on phones and expose native diff controls" {
  let (state, ctx, path, _) = pdf_fixture()
  let phone = { ..ctx, narrow: true, }
  assert_true(state.effective_diff_layout(phone) is ReviewInline)
  assert_true(state.effective_diff_layout(ctx) is ReviewSideBySide)

  let history_diff : @dock.GitHistoryDiff = {
    commit: "abcdef1234567",
    parent: Some("0123456789abc"),
    path: @pathx.Relative("src/main.mbt"),
    original_path: None,
    status: "modified",
    kind: "file",
  }
  let history_ctx = {
    ..phone,
    active_file: None,
    open_history_diffs: [history_diff],
    active_history_diff: Some(history_diff),
  }
  let loading_history = { ..state, tree_open: false, }
  let loading_fields = loading_history
    .document_toolbar(history_ctx, English, @mobile_shell.Form::new())
    .unwrap()
  assert_true(loading_fields["loading"] is True)

  let key = history_diff_key(history_diff)
  let history_docs = state.history_docs.copy()
  history_docs[key] = {
    diff: history_diff,
    generation: 1,
    original: HistoryBlobContent("fn main {\n  println(\"old\")\n}\n"),
    modified: HistoryBlobContent("fn main {\n  println(\"new\")\n}\n"),
  }
  let ready_history = { ..loading_history, history_docs, text_query: "new", }
  let diff_form = @mobile_shell.Form::new()
  let diff_fields = ready_history
    .document_toolbar(history_ctx, English, diff_form)
    .unwrap()
  assert_true(diff_fields["fitWidth"] is True)
  assert_true(
    diff_form.resolve("diffLayout", None) is Some(ToggleReviewDiffLayout),
  )
  assert_true(
    diff_form.resolve("modeToken", None)
    is Some(ReviewDiffModeSelected(ReviewDiffToken)),
  )
  assert_true(
    diff_form.resolve("ignoreComments", None)
    is Some(ToggleReviewDiffIgnoreComments),
  )
  assert_true(
    diff_form.resolve("ignoreTests", None) is Some(ToggleReviewDiffIgnoreTests),
  )
  assert_true(
    diff_form.resolve("nextMatch", None) is Some(TextSearchStepped(false)),
  )
  assert_true(diff_fields["search"] is { "count": String("1 / 1"), .. })

  let (review_state, review_ctx, _) = review_progress_state()
  let review_form = @mobile_shell.Form::new()
  let review_fields = { ..review_state, review_diff_ignore_comments: true, }
    .document_toolbar({ ..review_ctx, narrow: true, }, English, review_form)
    .unwrap()
  assert_true(
    review_form.resolve("markFile", None) is Some(ToggleReviewProgress),
  )
  assert_true(
    review_fields["extra"] is Array(items) &&
    items.any(item => {
      item is { "id": String("ignoreComments"), "selected": True, .. }
    }),
  )
  ignore(path)
}
