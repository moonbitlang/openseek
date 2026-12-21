///|
test "parse_view parses Option B fields, clamps context, and rejects invalid fences" {
  let body =
    #|path: artifact/proposal-v1.docx
    #|start: /docx/body/p[12]
    #|end: /docx/body/p[13]
    #|focus: 必须在 30 天内 .. 完成验收
    #|context: 2
    #|caption: 验收条款
  guard @workspace_file_ref.parse_view("openseek-file view", body, closed=true)
    is Some(parsed) else {
    fail("expected valid view")
  }
  assert_eq(parsed.file.path, "artifact/proposal-v1.docx")
  assert_eq(parsed.file.artifact_path(), Some("proposal-v1.docx"))
  assert_false(parsed.file.artifact)
  assert_true(parsed.file.kind is Document)
  assert_eq(
    parsed.focus,
    Some(Span(start="必须在 30 天内", end="完成验收")),
  )
  assert_eq(parsed.context, Some(2))
  assert_eq(parsed.caption, Some("验收条款"))
  assert_true(!parsed.cache_key().is_empty())

  assert_eq(
    @workspace_file_ref.parse_view(
      "openseek-file view",
      "path: a.docx",
      closed=false,
    ),
    None,
  )
  assert_eq(
    @workspace_file_ref.parse_view(
      "openseek-file view",
      "path: ../secret.txt",
      closed=true,
    ),
    None,
  )
  assert_eq(
    @workspace_file_ref.parse_view(
      "openseek-file view",
      "path: a.md\nbogus: 1",
      closed=true,
    ),
    None,
  )
  guard @workspace_file_ref.parse_view(
      "openseek-file view",
      "path: a.md\ncontext: 99",
      closed=true,
    )
    is Some(clamped) else {
    fail("clamped")
  }
  assert_eq(clamped.context, Some(@workspace_file_ref.MaxExcerptContext))
}

///|
test "markdown_parts degrades closed view fence to regular file card" {
  let md =
    #|Intro
    #|
    #|```openseek-file view
    #|path: artifact/report.docx
    #|start: p[2]
    #|```
  let parts = @workspace_file_ref.markdown_parts(md)
  assert_eq(parts.length(), 2)
  assert_true(parts[1] is File(f) && f.path == "artifact/report.docx")
}
