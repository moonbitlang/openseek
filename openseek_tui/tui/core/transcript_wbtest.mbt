///|
/// The whole text of each one-line block in `lines`, checking that none holds
/// a line break of its own.
fn texts(lines : Array[@doc.Text]) -> Array[String] {
  lines.map(line => {
    let rows = @doc.Doc([line]).layout(width=1_000_000)
    assert_eq(rows.length(), 1) catch {
      _ => abort("a block spans more than one line")
    }
    rows[0].text()
  })
}

///|
/// Whether every span of every block in `lines` has the default style.
fn all_plain(lines : Array[@doc.Text]) -> Bool {
  lines
  .iter()
  .all(line => {
    @doc.Doc([line])
    .layout(width=1_000_000)
    .iter()
    .all(row => row.spans().iter().all(span => span.style() == @style.default))
  })
}

///|
test "highlighted_lines splits lines as plain text does" {
  for
    content in [
      "one\ntwo", "one\r\ntwo", "one\rtwo", "one\n\n\ntwo", "trailing\n", "", "# Title\n```moonbit\nlet x = 1\n```",
    ] {
    assert_eq(
      texts(highlighted_lines(content, language="markdown")),
      texts(@doc.Text::plain(content).split_lines()),
    )
  }
}

///|
test "highlighted lines wrap as plain lines do" {
  let content = "# Plan\nRead [the docs](https://example.com) and run `moon test`.\n\tindented\n```moonbit\nlet answer : Int = 42 // the answer\n```"
  fn rows(lines : Array[@doc.Text], width : Int32) -> Array[String] {
    @doc.Doc(lines).layout(width~).map(row => row.text())
  }

  for width in [8, 15, 40] {
    assert_eq(
      rows(highlighted_lines(content, language="markdown"), width),
      rows(@doc.Text::plain(content).split_lines(), width),
    )
  }
}

///|
test "highlighted_lines falls back to plain text without a tokenizer" {
  // Highlighting must never keep a response from showing: a language the
  // engine does not know gives today's plain, unstyled lines.
  let content = "# Title\n\n```moonbit\nlet x = 1\n```"
  let lines = highlighted_lines(content, language="no-such-language")
  assert_eq(texts(lines), texts(@doc.Text::plain(content).split_lines()))
  assert_true(all_plain(lines))
}

///|
test "highlighted_lines leaves a response with a very long line plain" {
  // A long line could make highlighting slow (an unmatched `[` scans the rest
  // of its line) or split into a span per token; the whole response is then
  // shown as plain text instead.
  for
    long_line in [
      "[".repeat(MaxHighlightedLineLength + 1),
      // Lengths count UTF-16 code units: 1,001 emoji are 2,002 of them.
      "😀".repeat(MaxHighlightedLineLength / 2 + 1),
    ] {
    let long = "# Title\n" + long_line
    let lines = highlighted_lines(long, language="markdown")
    assert_eq(texts(lines), texts(@doc.Text::plain(long).split_lines()))
    assert_true(all_plain(lines))
  }
  // At the limit, the response is still coloured.
  let at_limit = "# Title\n" + "x".repeat(MaxHighlightedLineLength)
  assert_false(all_plain(highlighted_lines(at_limit, language="markdown")))
}

///|
test "highlighted_lines leaves a very long response plain" {
  let line = "{\"a\": 1, \"b\": 2}\n"
  let count = MaxHighlightedLength / line.length() + 1
  let long = "# Title\n```json\n" + line.repeat(count) + "```"
  let lines = highlighted_lines(long, language="markdown")
  assert_eq(texts(lines), texts(@doc.Text::plain(long).split_lines()))
  assert_true(all_plain(lines))
}
