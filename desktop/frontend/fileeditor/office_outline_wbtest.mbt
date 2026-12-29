///|
test "PDF outline event parses nested bookmarks and ignores invalid pages" {
  let (state, _, path, document) = pdf_fixture()
  let (_, ready) = apply_pdf_event(
    state, path, document, "{\"status\":\"ready\",\"pages\":12}",
  )
  let (_, outlined) = apply_pdf_event(
    ready,
    path,
    pdf_in(ready, path),
    "{\"status\":\"outline\",\"items\":[{\"title\":\"Chapter 1\",\"page\":1,\"items\":[{\"title\":\"1.1 Scope\",\"page\":3,\"items\":[]}]},{\"title\":\"External link\",\"page\":null,\"items\":[]},{\"title\":\"   \",\"page\":2,\"items\":[]},{\"title\":\"Appendix\",\"page\":12,\"items\":[]}]}",
  )
  assert_true(
    pdf_in(outlined, path).outline ==
    [
      {
        title: "Chapter 1",
        page: Some(1),
        items: [{ title: "1.1 Scope", page: Some(3), items: [], }],
      },
      { title: "External link", page: None, items: [], },
      { title: "Appendix", page: Some(12), items: [], },
    ],
  )
}

///|
test "Word outline parser reads embedded office-outline-metadata script" {
  let html =
    // language = htmlmixed
    #|<div class="word-pages"></div><script type="application/json" class="office-outline-metadata">{"items":[{"title":"Overview","level":1,"selector":"/docx/body/p[1]","path":"p[1]"},{"title":"Metrics","level":2,"selector":"/docx/body/p[4]","path":"p[4]"},{"title":"  ","level":2,"selector":"/docx/body/p[5]","path":"p[5]"}]}</script>
  let entries = parse_word_outline_from_surface(html)
  assert_true(
    entries ==
    [
      {
        title: "Overview",
        level: 1,
        selector: "/docx/body/p[1]",
        path: "p[1]",
      },
      { title: "Metrics", level: 2, selector: "/docx/body/p[4]", path: "p[4]", },
    ],
  )
  assert_true(parse_word_outline_from_surface("<div>plain</div>").is_empty())
}

///|
test "Office pages tab preference switches cleanly and survives owner change" {
  let (state, ctx, _, _) = pdf_fixture()
  assert_true(state.office_pages_tab == PagesThumbnails)
  let (_, outlined) = update(
    test_emit(),
    OfficePagesTabSelected(PagesOutline),
    state,
    ctx,
  )
  assert_true(outlined.office_pages_tab == PagesOutline)
  let other_owner = @interop.Host({
    ..ctx.owner.host().unwrap(),
    session: "other",
  })
  let switched = outlined.prepare_owner(other_owner, [])
  assert_true(switched.office_pages_tab == PagesOutline)
}
