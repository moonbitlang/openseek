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
