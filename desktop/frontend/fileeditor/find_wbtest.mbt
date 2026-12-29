///|
test "active_find_surface separates virtualized editor models from DOM and Office surfaces" {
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

  // Loaded MoonBit source -> virtualized CodeViewer.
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
    is Some((CodeViewer(label="main.mbt", ..), _)),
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

  // Rendered Markdown -> PageDom("markdown-viewer-host");
  // Markdown Source mode -> virtualized CodeViewer.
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
    is Some(
      (PageDom(container_id="markdown-viewer-host", label="README.md", ..), _),
    ),
  )
  let md_source_state = {
    ..md_state,
    markdown_view_modes: Map([(md_file, MarkdownSource)]),
  }
  assert_true(
    active_find_surface(md_source_state, md_ctx)
    is Some((CodeViewer(label="README.md", ..), _)),
  )

  // MBTI diagram surface -> None; MBTI source surface -> CodeViewer.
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
    is Some((CodeViewer(label="pkg.generated.mbti", ..), _)),
  )

  // Non-searchable tabs -> None.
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

  // Review diff on .mbt: Token/Tree -> PageDom, Line -> virtualized LineDiffViewer.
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
    is Some(
      (PageDom(container_id="semantic-review-host", label="main.mbt", ..), _),
    ),
  )
  assert_true(
    active_find_surface(
      { ..semantic_state, review_diff_mode: ReviewDiffLine, },
      diff_ctx,
    )
    is Some((LineDiffViewer(label="main.mbt", ..), _)),
  )
}
