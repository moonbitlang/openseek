///|
fn tokenizer(name : String) -> @highlight.Tokenizer raise {
  guard @syntax_languages.create_tokenizer(name) is Some(tokenizer) else {
    fail("no tokenizer for \{name}")
  }
  tokenizer
}

///|
/// The class of the span whose text is exactly `text`, if any.
fn class_of(html : String, text : String) -> String? {
  guard html.find(">\{text}</span>") is Some(end) else { return None }
  let before = html[:end].to_owned()
  guard before.rev_find("class=\"") is Some(start) else { return None }
  let rest = before[start + 7:].to_owned()
  guard rest.find("\"") is Some(close) else { return None }
  Some(rest[:close].to_owned())
}

///|
test "diff sides advance independently" {
  // The removed line opens a comment in the original file only; the added
  // and following context lines belong to the modified file.
  let html = @syntax_html.diff_preview(
    [
      Removed("/* open", line=Some(1)),
      Added("added = 1", line=Some(1)),
      Context("context = 2", old_line=Some(2), new_line=Some(2)),
    ],
    label="diff",
    tokenizer=tokenizer("javascript"),
  ).render_to_string()
  assert_eq(class_of(html, "/* open"), Some("mtk7"))
  assert_eq(class_of(html, "added"), Some("mtk4"))
  assert_eq(class_of(html, "context"), Some("mtk4"))
}

///|
test "a gap resets both sides" {
  let html = @syntax_html.diff_preview(
    [
      Context("/* open", old_line=Some(1), new_line=Some(1)),
      Gap,
      Added("after", line=Some(9)),
    ],
    label="diff",
    tokenizer=tokenizer("javascript"),
  ).render_to_string()
  assert_eq(class_of(html, "after"), Some("mtk4"))
}

///|
test "each side reads ahead only through its own rows" {
  // Markdown setext headings depend on the next line. In the modified file
  // the context line is followed by `===`; in the original, by `plain`.
  let modified_heading = @syntax_html.diff_preview(
    [
      Context("Title", old_line=Some(1), new_line=Some(1)),
      Removed("plain", line=Some(2)),
      Added("===", line=Some(2)),
    ],
    label="diff",
    tokenizer=tokenizer("markdown"),
  ).render_to_string()
  assert_eq(class_of(modified_heading, "Title"), Some("mtk3"))
  let original_heading = @syntax_html.diff_preview(
    [
      Context("Title", old_line=Some(1), new_line=Some(1)),
      Removed("===", line=Some(2)),
      Added("plain", line=Some(2)),
    ],
    label="diff",
    tokenizer=tokenizer("markdown"),
  ).render_to_string()
  assert_eq(class_of(original_heading, "Title"), Some("mtk1"))
  // Nothing is read past a gap.
  let gapped = @syntax_html.diff_preview(
    [
      Context("Title", old_line=Some(1), new_line=Some(1)),
      Gap,
      Added("===", line=Some(9)),
    ],
    label="diff",
    tokenizer=tokenizer("markdown"),
  ).render_to_string()
  assert_eq(class_of(gapped, "Title"), Some("mtk1"))
}

///|
test "numbered source escapes text and keeps state across clamped rows" {
  let lines = ["/*"]
  for _ in 0..<600 {
    lines.push("<x>")
  }
  lines.push("end */ y")
  let html = @syntax_html.numbered_source(
    lines.join("\n"),
    tokenizer=tokenizer("javascript"),
  ).render_to_string()
  assert_true(html.contains("lines skipped"))
  assert_false(html.contains("<x>"))
  // The tail is still inside the comment opened on the first line.
  assert_eq(class_of(html, "end */"), Some("mtk7"))
  assert_eq(class_of(html, "y"), Some("mtk4"))
}

///|
test "moonbit source uses the editor's MoonBit language" {
  let html = @syntax_html.moonbit_source_code("let s = \"a\" // c").render_to_string()
  assert_eq(class_of(html, "let"), Some("mtk3"))
  assert_eq(class_of(html, "// c"), Some("mtk7"))
}

///|
test "removed rows read ahead through the original side" {
  // In the original file `Title` is followed by the removed `===`.
  let html = @syntax_html.diff_preview(
    [
      Removed("Title", line=Some(1)),
      Added("Other", line=Some(1)),
      Removed("===", line=Some(2)),
    ],
    label="diff",
    tokenizer=tokenizer("markdown"),
  ).render_to_string()
  assert_eq(class_of(html, "Title"), Some("mtk3"))
  assert_eq(class_of(html, "Other"), Some("mtk1"))
}

///|
test "a gap resets the original side too" {
  let html = @syntax_html.diff_preview(
    [Removed("/* open", line=Some(1)), Gap, Removed("after", line=Some(9))],
    label="diff",
    tokenizer=tokenizer("javascript"),
  ).render_to_string()
  assert_eq(class_of(html, "after"), Some("mtk4"))
}

///|
test "each side tokenizes each of its rows once" {
  let calls : Array[String] = []
  let counting = @highlight.Mode::new("counting", initial=(), tokenize_line=(
    line,
    state,
    _,
  ) => {
    calls.push(line.to_owned())
    state
  }).tokenizer()
  let _ = @syntax_html.diff_preview(
    [
      Context("c", old_line=Some(1), new_line=Some(1)),
      Removed("r", line=Some(2)),
      Added("a", line=Some(2)),
    ],
    label="diff",
    tokenizer=counting,
  )
  assert_eq(calls, ["c", "c", "r", "a"])
}

///|
test "numbered source lexes skipped rows" {
  // The comment opens inside the clamped middle; the tail is still inside it.
  let lines = []
  for i in 0..<600 {
    lines.push(if i == 300 { "/*" } else { "x" })
  }
  lines.push("end */ y")
  let html = @syntax_html.numbered_source(
    lines.join("\n"),
    tokenizer=tokenizer("javascript"),
  ).render_to_string()
  assert_true(html.contains("lines skipped"))
  assert_eq(class_of(html, "end */"), Some("mtk7"))
}

///|
test "numbered source splits CRLF and CR like the engine" {
  // MoonBit's `#|` block in Markdown reads its next line for setext headings,
  // which only works if the `\r` is not left on the line.
  let source = "let s =\r\n  // language = markdown\r\n  #|Title\r\n  #|===\rlet t = 1"
  let html = @syntax_html.numbered_source(
    source,
    tokenizer=tokenizer("moonbit"),
  ).render_to_string()
  assert_false(html.contains("\r"))
  assert_eq(class_of(html, "Title"), Some("mtk3"))
  assert_true(html.contains(">5</span>"))
}

///|
test "read-ahead past the end is absent for any distance" {
  let far = @highlight.Mode::new("far", initial=(), lookahead=2147483647, tokenize_line=(
    line,
    state,
    sink,
  ) => {
    if sink.next_line(2147483647) is Some(_) || sink.next_line(1) is None {
      ()
    } else {
      sink.push(0, line.length(), @highlight.Tag::new(Keyword))
    }
    state
  }).tokenizer()
  let html = @syntax_html.numbered_source("a\nb", tokenizer=far).render_to_string()
  assert_eq(class_of(html, "a"), Some("mtk3"))
  assert_eq(class_of(html, "b"), Some("mtk1"))
}
