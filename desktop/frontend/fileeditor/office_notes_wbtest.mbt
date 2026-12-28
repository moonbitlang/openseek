///|
test "PPTX speaker notes parser extracts slide notes and skips blank entries" {
  let html =
    // language = htmlmixed
    #|<div class="pptx-slides"></div><script type="application/json" class="office-pptx-notes">{"slides":[{"page":1,"text":"Introduce Q4 roadmap.\nCall out retention."},{"page":2,"text":"   "},{"page":3,"text":"Q&A prompts."}]}</script>
  let notes = parse_pptx_notes_from_surface(html)
  assert_eq(notes.get(1), Some("Introduce Q4 roadmap.\nCall out retention."))
  assert_eq(notes.get(2), None)
  assert_eq(notes.get(3), Some("Q&A prompts."))
  assert_true(parse_pptx_notes_from_surface("<div>no notes</div>").is_empty())
}

///|
test "PDF fit-page, invert, and speaker notes preferences update and survive owner switches" {
  let (state, ctx, path, document) = pdf_fixture()
  let (_, ready) = apply_pdf_event(
    state, path, document, "{\"status\":\"ready\",\"pages\":4}",
  )
  let initial = office_zoom_preference(ready, path, @office_viewer.Pdf)
  assert_true(initial.fit_width)
  assert_false(initial.fit_page)

  let (_, fitted_page) = update(test_emit(), PdfFitPage, ready, ctx)
  let pref = office_zoom_preference(fitted_page, path, @office_viewer.Pdf)
  assert_false(pref.fit_width)
  assert_true(pref.fit_page)

  let (_, fitted_width) = update(test_emit(), PdfFitWidth, fitted_page, ctx)
  let pref2 = office_zoom_preference(fitted_width, path, @office_viewer.Pdf)
  assert_true(pref2.fit_width)
  assert_false(pref2.fit_page)

  let (_, manual) = update(
    test_emit(),
    OfficeZoomChanged("125"),
    fitted_width,
    ctx,
  )
  let pref3 = office_zoom_preference(manual, path, @office_viewer.Pdf)
  assert_false(pref3.fit_width)
  assert_false(pref3.fit_page)
  assert_eq(pref3.zoom, 125)

  let (_, inverted) = update(test_emit(), PdfInvertToggled, manual, ctx)
  assert_true(inverted.pdf_invert_dark)
  let (_, notes_open) = update(test_emit(), OfficeNotesToggled, inverted, ctx)
  assert_true(notes_open.office_notes_open)

  let other_owner = @interop.Host({
    ..ctx.owner.host().unwrap(),
    session: "other",
  })
  let switched = notes_open.prepare_owner(other_owner, [])
  assert_true(switched.pdf_invert_dark)
  assert_true(switched.office_notes_open)
}

///|
test "narrow Excel accepts width fitting until the reader chooses a zoom" {
  let (state, ctx, _) = excel_copy_state()
  let path = ctx.active_file.unwrap()
  let fit = OfficeWidthFitted(
    ctx.owner,
    state.surface_epoch(ctx.owner),
    path,
    60,
  )
  let (_, wide) = update(test_emit(), fit, state, ctx)
  assert_false(wide.office_zoom_preferences.contains(path))
  let phone = { ..ctx, narrow: true, }
  let (_, fitted) = update(test_emit(), fit, state, phone)
  assert_eq(fitted.office_zoom_preferences[path].zoom, 60)
  let (_, manual) = update(test_emit(), OfficeZoomChanged("100"), fitted, phone)
  let (_, late) = update(test_emit(), fit, manual, phone)
  assert_eq(late.office_zoom_preferences[path].zoom, 100)
  assert_false(late.office_zoom_preferences[path].fit_width)
}

///|
test "PowerPoint defaults to fit-width with slide thumbnails hidden until toggled" {
  let (state, ctx, path, _) = pdf_fixture()
  let pref = office_zoom_preference(state, path, @office_viewer.PowerPoint)
  assert_true(pref.fit_width)
  assert_false(pref.fit_page)
  assert_eq(pref.zoom, 100)
  assert_false(state.office_pages_open)

  let (_, opened) = update(test_emit(), OfficePagesToggled, state, ctx)
  assert_true(opened.office_pages_open)
  let (_, closed) = update(test_emit(), OfficePagesToggled, opened, ctx)
  assert_false(closed.office_pages_open)
}
