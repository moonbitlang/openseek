///|
fn render_menus_for_test(
  source : String,
  registry : Map[String, String],
  next_id : Ref[Int32],
) -> RenderedMarkdown {
  render_markdown_with_menus(
    {
      source,
      locale: English,
      class: "msg-content markdown",
      defer_artifacts: false,
      artifact_view: None,
    },
    _ => @cmd.none,
    "test-md",
    registry,
    next_id,
  )
}

///|
test "markdown link menus keep stable IDs across streaming appends and mint new IDs on target change" {
  let registry : Map[String, String] = Map([])
  let next_id : Ref[Int32] = Ref(0)

  let plain = render_menus_for_test("Plain paragraph.", registry, next_id)
  assert_eq(plain.entries.length(), 0)

  let first = render_menus_for_test(
    "See [docs](https://example.com/a)", registry, next_id,
  )
  assert_eq(first.entries.length(), 1)
  let first_id = first.entries[0].0
  assert_eq(first.entries[0].1, WebLink("https://example.com/a"))

  // Appending prose and a second paragraph preserves the first link's menu ID.
  let appended = render_menus_for_test(
    "See [docs](https://example.com/a) and more.\n\nSecond [link](https://example.com/b).",
    registry, next_id,
  )
  assert_eq(appended.entries.length(), 2)
  assert_eq(appended.entries[0].0, first_id)
  assert_true(appended.entries[1].0 != first_id)

  // Changing the destination at the same position mints a fresh menu ID.
  let changed = render_menus_for_test(
    "See [docs](https://example.com/a-v2) and more.", registry, next_id,
  )
  assert_eq(changed.entries.length(), 1)
  assert_true(changed.entries[0].0 != first_id)
  assert_eq(changed.entries[0].1, WebLink("https://example.com/a-v2"))
}

///|
test "repeated links and citation source cards get independent menu IDs" {
  let registry : Map[String, String] = Map([])
  let next_id : Ref[Int32] = Ref(0)

  let repeated = render_menus_for_test(
    "[a](https://example.com) and [a](https://example.com)", registry, next_id,
  )
  assert_eq(repeated.entries.length(), 2)
  assert_true(repeated.entries[0].0 != repeated.entries[1].0)

  let cited = render_menus_for_test(
    "Claim[^1].\n\n[^1]: [Primary](https://example.com/p) — also see [secondary](https://example.com/s).",
    registry, next_id,
  )
  // Expect 3 menus: inline citation ref, secondary link in card, and source card title.
  assert_eq(cited.entries.length(), 3)
  assert_eq(cited.entries[0].1, WebLink("https://example.com/p"))
  assert_eq(cited.entries[1].1, WebLink("https://example.com/s"))
  assert_eq(cited.entries[2].1, WebLink("https://example.com/p"))
  assert_true(cited.entries[0].0 != cited.entries[1].0)
  assert_true(cited.entries[0].0 != cited.entries[2].0)
  assert_true(cited.entries[1].0 != cited.entries[2].0)
}
