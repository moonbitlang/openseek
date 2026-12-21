///|
fn markdown_test_state(path : String) -> (State, Ctx, @common.Uri) raise {
  let file = test_file(path)
  let docs = owned_state().docs.copy()
  docs[file] = loaded_doc(path)
  let state = { ..owned_state(), docs, }
  let ctx = { ..test_ctx(), open_files: [file], active_file: Some(file), }
  (state, ctx, file)
}

///|
fn shows_markdown_source(state : State, path : @common.Uri) -> Bool {
  guard state.docs.get(path) is Some(doc) else { return false }
  markdown_source_selected(state, path, doc)
}

///|
test "ordinary Markdown tabs render by default and toggle to source" {
  let (state, ctx, file) = markdown_test_state("docs/README.md")
  assert_true(markdown_view_available(state, ctx))
  assert_true(state.markdown_view_mode(file) is MarkdownRendered)
  assert_false(shows_markdown_source(state, file))

  let (_, source) = update(
    test_emit(),
    MarkdownViewModeSelected(MarkdownSource),
    state,
    ctx,
  )
  assert_true(source.markdown_view_mode(file) is MarkdownSource)
  assert_true(shows_markdown_source(source, file))
  // The toggle changes only the presentation; the document is not reread.
  assert_true(source.docs.get(file) == state.docs.get(file))

  let (_, repeated) = update(
    test_emit(),
    MarkdownViewModeSelected(MarkdownSource),
    source,
    ctx,
  )
  assert_true(repeated == source)

  let (_, rendered) = update(
    test_emit(),
    MarkdownViewModeSelected(MarkdownRendered),
    source,
    ctx,
  )
  assert_true(rendered.markdown_view_mode(file) is MarkdownRendered)
  assert_false(shows_markdown_source(rendered, file))
}

///|
test "each Markdown tab keeps its own view, and closing forgets it" {
  let (state, ctx, readme) = markdown_test_state("README.md")
  let guide = test_file("docs/guide.mbt.md")
  let docs = state.docs.copy()
  docs[guide] = loaded_doc("docs/guide.mbt.md")
  let state = { ..state, docs, }
  let ctx = { ..ctx, open_files: [readme, guide], }

  let (_, source) = update(
    test_emit(),
    MarkdownViewModeSelected(MarkdownSource),
    state,
    ctx,
  )
  assert_true(shows_markdown_source(source, readme))
  assert_false(shows_markdown_source(source, guide))

  // A positioned open (search hit, go-to-definition) reveals its range in
  // whichever view the tab shows, so the selection is kept.
  let (_, positioned) = open_document(
    test_emit(),
    source,
    ctx,
    readme,
    name="README.md",
    range=Some(@common.Range(3, 1, 3, 8)),
    had_active=true,
  )
  assert_true(positioned.markdown_view_mode(readme) is MarkdownSource)

  let (_, closed) = close_document(
    test_emit(),
    positioned,
    { ..ctx, open_files: [guide], active_file: Some(guide), },
    readme,
    next=Some(guide),
    was_active=true,
  )
  assert_true(closed.markdown_view_modes.get(readme) is None)
  assert_true(closed.markdown_view_mode(readme) is MarkdownRendered)
}

///|
test "reviews and history comparisons keep rendered Markdown" {
  let path = @pathx.Relative("README.md")
  let file = test_file(path.0)
  let docs = owned_state().docs.copy()
  docs[file] = reviewed_doc(
    path,
    test_modified_change(path),
    baseline="# Old",
    view_mode=ReviewSource,
  )
  let state = { ..owned_state(), docs, }
  let ctx = { ..test_ctx(), open_files: [file], active_file: Some(file), }
  assert_false(markdown_view_available(state, ctx))
  let (_, after) = update(
    test_emit(),
    MarkdownViewModeSelected(MarkdownSource),
    state,
    ctx,
  )
  assert_true(after == state)
  // A selection made before the file entered review does not apply to it.
  let markdown_view_modes = state.markdown_view_modes.copy()
  markdown_view_modes[file] = MarkdownSource
  assert_false(shows_markdown_source({ ..state, markdown_view_modes, }, file))

  let (ordinary, _, _) = markdown_test_state("README.md")
  let history = {
    ..ctx,
    active_file: None,
    active_history_diff: Some({
      commit: "commit",
      parent: Some("parent"),
      path,
      original_path: None,
      status: "M",
      kind: "modified",
    }),
  }
  assert_false(markdown_view_available(ordinary, history))
  let (_, after) = update(
    test_emit(),
    MarkdownViewModeSelected(MarkdownSource),
    ordinary,
    history,
  )
  assert_true(after == ordinary)
}

///|
test "non-Markdown documents do not expose or accept the Markdown view" {
  let (state, ctx, _) = markdown_test_state("src/main.mbt")
  assert_false(markdown_view_available(state, ctx))
  let (_, after) = update(
    test_emit(),
    MarkdownViewModeSelected(MarkdownSource),
    state,
    ctx,
  )
  assert_true(after == state)
}

///|
test "Markdown source is coloured as Markdown and literate MoonBit keeps moon ide" {
  assert_eq(viewer_language_id("README.md", markdown_source=true), "markdown")
  assert_eq(viewer_language_id("tour.mbt.md", markdown_source=true), "markdown")
  assert_eq(viewer_language_id("tour.mbt.md", markdown_source=false), "moonbit")
  assert_eq(viewer_language_id("main.mbt", markdown_source=true), "moonbit")
  let literate = feedback_test_model("file", "/pkg/tour.mbt.md", "# Tour")
  let readme = feedback_test_model("file", "/pkg/README.md", "# Readme")
  defer literate.dispose()
  defer readme.dispose()
  assert_true(uses_moon_ide(literate))
  assert_false(uses_moon_ide(readme))
}

///|
test "only literate MoonBit Markdown reaches the moon ide providers" {
  let selector = moon_ide_model_selector()
  let literate = feedback_test_model(
    @resource.Scheme,
    "/pkg/tour.mbt.md",
    "# Tour",
  )
  let readme = feedback_test_model(@resource.Scheme, "/pkg/README.md", "# Hi")
  defer literate.dispose()
  defer readme.dispose()
  assert_true(selector.score(literate) > 0)
  // An ordinary Markdown source view offers no MoonBit navigation commands.
  assert_eq(selector.score(readme), 0)
}

///|
test "a Cloud conversation round trip keeps a settled tab's Markdown view" {
  let emit = test_emit()
  let a = cloud_ctx("account", "a", 1)
  let b = cloud_ctx("account", "b", 1)
  let path = a.resource(Relative("README.md")).unwrap()
  let a = { ..a, open_files: [path], active_file: Some(path), }
  let (state, _) = sync(emit, State::empty(), a)
  let state = { ..state, docs: Map([(path, loaded_doc("README.md"))]), }
  let (_, source) = update(
    emit,
    MarkdownViewModeSelected(MarkdownSource),
    state,
    a,
  )
  assert_true(shows_markdown_source(source, path))
  let (away, _) = sync(emit, source, b)
  let (returned, _) = sync(emit, away, a)
  assert_true(shows_markdown_source(returned, path))
  let prepared = away.prepare_owner(a.owner, a.open_files, cloud_epoch=1)
  let (prepared, _) = sync(emit, prepared, a)
  assert_true(shows_markdown_source(prepared, path))
}
