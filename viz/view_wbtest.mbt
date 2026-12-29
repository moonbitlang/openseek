///|
test "excerpt_card_subtitle formats caption, location, dedup, and fallback cleanly" {
  let sub = (body : String) => {
    guard @workspace_file_ref.parse_view(
        "openseek-file view",
        body,
        closed=true,
      )
      is Some(excerpt) else {
      fail("parse_view failed for \{body}")
    }
    excerpt_card_subtitle(excerpt)
  }
  assert_eq(
    sub(
      "path: artifact/sales.xlsx\nstart: 季度汇总!A4:D8\ncaption: 营收汇总",
    ),
    "营收汇总 · 季度汇总 A4:D8",
  )
  assert_eq(
    sub(
      "path: docs/spec.md\nstart: heading: Architecture\ncaption: Architecture",
    ),
    "Architecture",
  )
  assert_eq(sub("path: artifact/chart.png\ncaption: 趋势图"), "趋势图")
  assert_eq(sub("path: docs/deck.pptx\nstart: slide[2]/shape[1]"), "Slide 2")
  assert_eq(sub("path: docs/plan.docx\nstart: /docx/body/p[2]"), "Document")
}

///|
test "terminal_projects_files projects Finished answers only and workspace_file_content renders view fences" {
  assert_true(terminal_projects_files(Finished("done")))
  assert_false(terminal_projects_files(ContextYield("[context ceiling]")))
  assert_false(terminal_projects_files(Aborted("stopped")))
  assert_false(terminal_projects_files(Interrupted("cancel")))
  assert_false(terminal_projects_files(MaxStepsExhausted))
  assert_false(terminal_projects_files(Failed("err")))
  let answer =
    // language = markdown
    #|Summary:
    #|
    #|```openseek-file view
    #|path: artifact/sales.xlsx
    #|start: 季度汇总!A4:D8
    #|caption: 营收汇总
    #|```
  let nodes = workspace_file_content(answer, session_id="s1")
  assert_eq(nodes.length(), 2)
  // Exercise terminal_card across both Finished (projects cards) and non-Finished (plain text).
  ignore(
    terminal_card(
      1,
      "12:00:00",
      Finished(answer),
      step_label="step 1",
      session_id="s1",
    ),
  )
  ignore(
    terminal_card(
      2,
      "12:00:01",
      Failed(answer),
      step_label="step 2",
      session_id="s1",
    ),
  )
  ignore(
    terminal_card(
      3,
      "12:00:02",
      Aborted(answer),
      step_label="step 3",
      session_id="s1",
    ),
  )
}
