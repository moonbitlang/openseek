///|
fn semantic_selection_input() -> Input raise {
  {
    model: "deepseek-v4-flash",
    thinking: Some(ThinkingHigh),
    owner: Host({
      channel: @interop.ChannelId::Local,
      session: "semantic-selection",
    }),
    cloud_access: None,
    root: Some(@common.Uri::parse("file:///work")),
  }
}

///|
fn semantic_selection_hit(
  rule_id : String,
  path : String,
  line : Int32,
  source : String,
) -> @protocol.SemanticSearchHit {
  {
    path,
    rule_id,
    description: None,
    start_line: line,
    start_column: 1,
    end_line: line,
    end_column: 1 + source.length(),
    matched_source: source,
    source_context: [{ line, text: source, is_match: true, }],
  }
}

///|
fn semantic_selection_fixture() -> (
  Input,
  State,
  @protocol.SemanticSearchHit,
  @protocol.SemanticSearchHit,
  @protocol.SemanticSearchHit,
  @protocol.SemanticSearchHit,
) raise {
  let input = semantic_selection_input()
  let a1 = semantic_selection_hit("inspect($x)", "src/a.mbt", 2, "inspect(one)")
  let a2 = semantic_selection_hit("inspect($x)", "src/a.mbt", 5, "inspect(two)")
  let b1 = semantic_selection_hit(
    "inspect($x)", "src/b.mbt", 3, "inspect(three)",
  )
  let m1 = semantic_selection_hit("match($x)", "src/a.mbt", 9, "match(x)")
  let loading = State::empty()
    .handle(ModeChanged(Semantic), input)
    .handle(IncludeChanged("src/**"), input)
    .handle(ExcludeChanged("**/*.snap"), input)
    .handle(PatternChanged(0, "inspect($x)"), input)
    .handle(AddPattern, input)
    .handle(PatternChanged(1, "match($x)"), input)
    .handle(Submit, input)
  let generation = loading.page.generation
  let ready = loading.handle(
    SemanticLoaded(owner=input.owner, root="/work", generation~, reply={
      root: "/work",
      generation,
      matches: [a1, a2, b1, m1],
      match_count: 4,
      file_count: 2,
      limit_hit: false,
      cancelled: false,
      partial: false,
      error: None,
    }),
    input,
  )
  (input, ready, a1, a2, b1, m1)
}

///|
test "semantic hit toggling updates selection snapshot and reference payload" {
  let (input, ready, a1, _, _, _) = semantic_selection_fixture()
  assert_true(ready.selected_semantic_reference("/work") is None)
  let selected_one = ready.handle(
    ToggleSemanticHit(semantic_hit_key(a1)),
    input,
  )
  // Earlier snapshots stay immutable.
  assert_true(ready.page.selected.is_empty())
  assert_true(ready.selected_semantic_reference("/work") is None)
  assert_eq(selected_one.page.semantic_selection_revision, 1)
  guard selected_one.selected_semantic_reference("/work") is Some(reference) else {
    fail("expected a semantic search reference after selecting a hit")
  }
  assert_eq(reference.id, "semantic-search-\{selected_one.page.generation}-1")
  assert_eq(reference.root, "/work")
  assert_eq(reference.patterns, ["inspect($x)", "match($x)"])
  assert_eq(reference.include_glob, "src/**")
  assert_eq(reference.exclude_glob, "**/*.snap")
  assert_eq(reference.matches.length(), 1)
  assert_eq(reference.matches[0].rule_id, "inspect($x)")
  assert_eq(reference.matches[0].file, "src/a.mbt")
  assert_eq(reference.matches[0].start_line, 2)
  assert_eq(reference.matches[0].matched_source, "inspect(one)")
  // Toggling the same hit again deselects it and drops the reference.
  let deselected = selected_one.handle(
    ToggleSemanticHit(semantic_hit_key(a1)),
    input,
  )
  assert_true(deselected.page.selected.is_empty())
  assert_eq(deselected.page.semantic_selection_revision, 2)
  assert_true(deselected.selected_semantic_reference("/work") is None)
}

///|
test "semantic file and pattern group toggles upgrade partial selections before clearing" {
  let (input, ready, a1, a2, b1, m1) = semantic_selection_fixture()
  // Start with a partial selection inside `src/a.mbt` under `inspect($x)`.
  let partial_file = ready.handle(
    ToggleSemanticHit(semantic_hit_key(a1)),
    input,
  )
  assert_false(
    partial_file.page.semantic_group_selected(
      pattern="inspect($x)",
      path="src/a.mbt",
    ),
  )
  assert_false(partial_file.page.semantic_group_selected(pattern="inspect($x)"))
  // Toggling the partially selected file upgrades it to fully selected without
  // touching other files or patterns.
  let full_file = partial_file.handle(
    ToggleSemanticGroup(pattern="inspect($x)", path=Some("src/a.mbt")),
    input,
  )
  assert_true(
    full_file.page.semantic_group_selected(
      pattern="inspect($x)",
      path="src/a.mbt",
    ),
  )
  assert_false(full_file.page.semantic_group_selected(pattern="inspect($x)"))
  assert_true(full_file.page.selected.contains(semantic_hit_key(a1)))
  assert_true(full_file.page.selected.contains(semantic_hit_key(a2)))
  assert_false(full_file.page.selected.contains(semantic_hit_key(b1)))
  assert_false(full_file.page.selected.contains(semantic_hit_key(m1)))
  // Toggling the partially selected pattern upgrades it to select every hit
  // under `inspect($x)` while leaving `match($x)` unselected.
  let full_pattern = full_file.handle(
    ToggleSemanticGroup(pattern="inspect($x)", path=None),
    input,
  )
  assert_true(full_pattern.page.semantic_group_selected(pattern="inspect($x)"))
  assert_true(
    full_pattern.page.semantic_group_selected(
      pattern="inspect($x)",
      path="src/b.mbt",
    ),
  )
  assert_false(full_pattern.page.semantic_group_selected(pattern="match($x)"))
  guard full_pattern.selected_semantic_reference("/work") is Some(reference) else {
    fail("expected selected reference for full pattern group")
  }
  assert_eq(reference.matches.map(item => (item.file, item.start_line)), [
    ("src/a.mbt", 2),
    ("src/a.mbt", 5),
    ("src/b.mbt", 3),
  ])
  // Toggling a fully selected file clears only that file's hits.
  let file_cleared = full_pattern.handle(
    ToggleSemanticGroup(pattern="inspect($x)", path=Some("src/a.mbt")),
    input,
  )
  assert_false(file_cleared.page.selected.contains(semantic_hit_key(a1)))
  assert_false(file_cleared.page.selected.contains(semantic_hit_key(a2)))
  assert_true(file_cleared.page.selected.contains(semantic_hit_key(b1)))
  // Toggling a fully selected pattern clears all of its hits while preserving
  // selections under other patterns.
  let both_patterns = full_pattern.handle(
    ToggleSemanticGroup(pattern="match($x)", path=None),
    input,
  )
  let inspect_cleared = both_patterns.handle(
    ToggleSemanticGroup(pattern="inspect($x)", path=None),
    input,
  )
  assert_false(
    inspect_cleared.page.semantic_group_selected(pattern="inspect($x)"),
  )
  assert_true(inspect_cleared.page.semantic_group_selected(pattern="match($x)"))
  guard inspect_cleared.selected_semantic_reference("/work") is Some(remaining) else {
    fail("expected other pattern's selection to remain")
  }
  assert_eq(remaining.matches.length(), 1)
  assert_eq(remaining.matches[0].rule_id, "match($x)")
}

///|
test "ClearSelection and switching to Text mode both clear semantic selection" {
  let (input, ready, a1, _, _, _) = semantic_selection_fixture()
  let selected = ready
    .handle(ToggleSemanticGroup(pattern="inspect($x)", path=None), input)
    .handle(SetSemanticResultFilter(SelectedSemanticResults), input)
  assert_true(selected.selected_semantic_reference("/work") is Some(_))
  let before_revision = selected.page.semantic_selection_revision
  let cleared = selected.handle(ClearSelection, input)
  assert_true(cleared.page.selected.is_empty())
  assert_eq(cleared.page.semantic_selection_revision, before_revision + 1)
  assert_true(cleared.selected_semantic_reference("/work") is None)
  // Clearing selection retains the semantic search results.
  assert_eq(cleared.page.semantic.hits.length(), 4)
  // Switching to Text mode clears both selection and semantic hits while
  // preserving the configured semantic patterns.
  let reselected = cleared.handle(
    ToggleSemanticHit(semantic_hit_key(a1)),
    input,
  )
  assert_true(reselected.selected_semantic_reference("/work") is Some(_))
  let text_mode = reselected.handle(ModeChanged(Text), input)
  assert_true(text_mode.page.mode is Text)
  assert_true(text_mode.page.selected.is_empty())
  assert_true(text_mode.page.semantic.hits.is_empty())
  assert_true(text_mode.selected_semantic_reference("/work") is None)
  assert_eq(text_mode.page.semantic.patterns, ["inspect($x)", "match($x)"])
}
