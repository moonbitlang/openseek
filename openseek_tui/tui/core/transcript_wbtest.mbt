///|
/// The text of each one-line block in `lines`.
fn texts(lines : Array[@doc.Text]) -> Array[String] {
  lines.map(line => line.first_line(width=200).text())
}

///|
test "highlighted_lines splits lines as plain text does" {
  for
    content in [
      "one\ntwo", "one\r\ntwo", "one\n\n\ntwo", "trailing\n", "", "# Title\n```moonbit\nlet x = 1\n```",
    ] {
    assert_eq(
      texts(highlighted_lines(content, language="markdown")),
      texts(@doc.Text::plain(content).split_lines()),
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
  for line in lines {
    for span in line.first_line(width=200).spans() {
      assert_eq(span.style(), @style.default)
    }
  }
}

///|
test "highlighted_lines leaves a response with a very long line plain" {
  // A long line could make highlighting slow (an unmatched `[` scans the rest
  // of its line) or split into a span per token; the whole response is then
  // shown as plain text instead.
  let long = "# Title\n" + "[".repeat(MaxHighlightedLineLength + 1)
  let lines = highlighted_lines(long, language="markdown")
  assert_eq(texts(lines), texts(@doc.Text::plain(long).split_lines()))
  assert_true(
    lines[0]
    .first_line(width=200)
    .spans()
    .iter()
    .all(span => span.style() == @style.default),
  )
  // At the limit, the response is still coloured.
  let at_limit = "# Title\n" + "x".repeat(MaxHighlightedLineLength)
  assert_true(
    highlighted_lines(at_limit, language="markdown")[0]
    .first_line(width=200)
    .spans()
    .iter()
    .any(span => span.style() != @style.default),
  )
}
