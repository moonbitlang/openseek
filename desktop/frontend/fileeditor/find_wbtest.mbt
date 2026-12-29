///|
test "find_literal_ranges_in_lines matches case-insensitively with UTF-16 columns and Unicode expansion" {
  assert_eq(find_literal_ranges_in_lines(["hello"], ""), [])

  // Multiple non-overlapping case-insensitive matches across lines.
  let ascii = find_literal_ranges_in_lines(
    ["fn Foo() { foo + FOO }", "aaaa"],
    "foo",
  )
  assert_eq(ascii, [
    @common.Range(1, 4, 1, 7),
    @common.Range(1, 12, 1, 15),
    @common.Range(1, 18, 1, 21),
  ])
  assert_eq(find_literal_ranges_in_lines(["aaaa"], "aa"), [
    @common.Range(1, 1, 1, 3),
    @common.Range(1, 3, 1, 5),
  ])

  // Surrogate pairs (emoji = 2 UTF-16 code units) and CJK text preserve exact UTF-16 columns.
  let unicode = find_literal_ranges_in_lines(
    ["🚀 MoonBit 搜索 moonbit"],
    "MOONBIT",
  )
  assert_eq(unicode, [@common.Range(1, 4, 1, 11), @common.Range(1, 15, 1, 22)])

  // Unicode case-folding length expansion: '\u0130' (1 UTF-16 unit) lowers to "i\u0307" (2 units).
  let expanded = find_literal_ranges_in_lines(["A\u0130B"], "\u0130b")
  assert_eq(expanded, [@common.Range(1, 2, 1, 4)])

  // Respects max_matches cap.
  let capped = find_literal_ranges_in_lines(["x x x x"], "x", max_matches=2)
  assert_eq(capped.length(), 2)
}

///|
test "active_find_surface classifies preview surfaces and excludes non-searchable states" {
  let code_file = test_file("src/main.mbt")
  let md_file = test_file("README.md")
  let mbti_file = test_file("pkg.generated.mbti")
  let img_file = test_file("logo.png")
  let change : ChangedFile = {
    path: Relative("src/main.mbt"),
    original_path: None,
    index_status: " ",
    worktree_status: "M",
    kind: ChangeModified,
  }
  let base_ctx = { ..test_ctx(), panel_open: true, }

  // Loaded MoonBit source -> ViewerModel.
  let code_state = {
    ..owned_state(),
    docs: Map([(code_file, loaded_doc("main.mbt"))]),
  }
  assert_true(
    active_find_surface(code_state, {
      ..base_ctx,
      open_files: [code_file],
      active_file: Some(code_file),
    })
    is Some((ViewerModel, _)),
  )

  // Closed panel or narrow open tree -> None.
  assert_true(
    active_find_surface(code_state, {
      ..base_ctx,
      panel_open: false,
      open_files: [code_file],
      active_file: Some(code_file),
    })
    is None,
  )
  assert_true(
    active_find_surface({ ..code_state, tree_open: true, }, {
      ..base_ctx,
      narrow: true,
      open_files: [code_file],
      active_file: Some(code_file),
    })
    is None,
  )

  // Rendered Markdown -> DomContainer("markdown-viewer-host"); Source mode -> ViewerModel.
  let md_state = {
    ..owned_state(),
    docs: Map([(md_file, loaded_doc("README.md"))]),
  }
  let md_ctx = {
    ..base_ctx,
    open_files: [md_file],
    active_file: Some(md_file),
  }
  assert_true(
    active_find_surface(md_state, md_ctx)
    is Some((DomContainer("markdown-viewer-host"), _)),
  )
  let md_source_state = {
    ..md_state,
    markdown_view_modes: Map([(md_file, MarkdownSource)]),
  }
  assert_true(
    active_find_surface(md_source_state, md_ctx) is Some((ViewerModel, _)),
  )

  // MBTI diagram surface -> None; MBTI source surface -> ViewerModel.
  let mbti_state = {
    ..owned_state(),
    docs: Map([(mbti_file, loaded_doc("pkg.generated.mbti"))]),
    mbti_view_modes: Map([(mbti_file, MbtiDiagram)]),
  }
  let mbti_ctx = {
    ..base_ctx,
    open_files: [mbti_file],
    active_file: Some(mbti_file),
  }
  assert_true(active_find_surface(mbti_state, mbti_ctx) is None)
  assert_true(
    active_find_surface({ ..mbti_state, mbti_view_modes: Map([]), }, mbti_ctx)
    is Some((ViewerModel, _)),
  )

  // Image, Binary, Oversized, Loading -> None.
  for
    non_text in [
      TabImage(url="blob:1", sig="s"),
      TabBinary,
      TabOversized,
      TabLoading,
    ] {
    let st = {
      ..owned_state(),
      docs: Map([
        (
          img_file,
          { name: "logo.png", state: non_text, review: None, stale: false, },
        ),
      ]),
    }
    assert_true(
      active_find_surface(st, {
        ..base_ctx,
        open_files: [img_file],
        active_file: Some(img_file),
      })
      is None,
    )
  }

  // Review diff on .mbt: Token/Tree -> DomContainer("semantic-review-host"), Line -> LineDiffModel.
  let diff_doc : Doc = {
    name: "main.mbt",
    state: TabLoaded(content="fn main { 2 }", sig="v2"),
    review: Some({
      generation: 1,
      working_generation: 1,
      baseline: ReviewContent("fn main { 1 }"),
      view_mode: ReviewDiff,
      selected: change,
    }),
    stale: false,
  }
  let semantic_state = {
    ..owned_state(),
    review_diff_mode: ReviewDiffToken,
    docs: Map([(code_file, diff_doc)]),
  }
  let diff_ctx = {
    ..base_ctx,
    open_files: [code_file],
    active_file: Some(code_file),
  }
  assert_true(
    active_find_surface(semantic_state, diff_ctx)
    is Some((DomContainer("semantic-review-host"), _)),
  )
  assert_true(
    active_find_surface(
      { ..semantic_state, review_diff_mode: ReviewDiffLine, },
      diff_ctx,
    )
    is Some((LineDiffModel, _)),
  )
}
