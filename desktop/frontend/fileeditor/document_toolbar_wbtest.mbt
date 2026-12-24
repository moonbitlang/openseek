///|
test "native document controls follow the rendered PDF and dispatch the viewer's own commands" {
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
  assert_true(locked.document_toolbar(phone, English, pending) is None)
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
  let other = { ..ready, tree_open: true, }
  assert_true(
    other.document_toolbar(phone, English, @mobile_shell.Form::new()) is None,
  )
}

///|
test "only supported files reserve the native header before their bytes arrive" {
  let (state, ctx, path, _) = pdf_fixture()
  let phone = { ..ctx, narrow: true, }
  let panel = { ..state, tree_open: false, }
  for
    name in [
      "slides.pptx", "report.DOCX", "sheet.xlsx", "report.pdf", "source.mbt",
    ] {
    panel.docs[path] = { ..state.docs[path], name, state: TabLoading, }
    let controls = panel.document_toolbar(
      phone,
      English,
      @mobile_shell.Form::new(),
    )
    assert_eq(controls is Some(_), name != "source.mbt")
  }
  panel.docs[path] = {
    ..state.docs[path],
    name: "report.pdf",
    state: TabBinary,
  }
  assert_true(
    panel.document_toolbar(phone, English, @mobile_shell.Form::new()) is None,
  )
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
