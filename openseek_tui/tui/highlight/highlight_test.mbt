///|
test "tag_style draws tags in basic terminal colours" {
  fn style(tag : @syntax.Tag) {
    @highlight.tag_style(tag)
  }

  fn tag(token_type : @syntax.TokenType) {
    @syntax.Tag::new(token_type)
  }

  assert_eq(style(tag(Keyword)), Style(foreground=Basic(Magenta)))
  assert_eq(style(tag(String)), Style(foreground=Basic(Green)))
  assert_eq(style(tag(Number)), Style(foreground=Basic(Yellow)))
  assert_eq(
    style(tag(Variable).add(Builtin).add(Readonly)),
    Style(foreground=Basic(Yellow)),
  )
  assert_eq(style(tag(Comment)), @style.dim)
  assert_eq(style(tag(Type)), Style(foreground=Basic(Cyan)))
  assert_eq(style(tag(Function)), Style(foreground=Basic(Blue)))
  assert_eq(style(tag(Invalid)), Style(foreground=Basic(Red)))
  // Headings and emphasis are bold or italic; keywords stay regular.
  assert_eq(style(tag(Heading)), Style(foreground=Basic(Magenta), bold=true))
  assert_eq(style(tag(Strong)), Style(bold=true))
  assert_eq(style(tag(Emphasis)), Style(italic=true))
  // The bulk of a line stays in the terminal's own colour.
  let plain : Array[@syntax.TokenType] = [
    Variable,
    Property,
    Operator,
    Punctuation,
  ]
  for token_type in plain {
    assert_eq(style(tag(token_type)), @style.default)
  }
}

///|
test "tag_style uses neither black nor white nor RGB" {
  for token_type in @syntax.token_types {
    let tag = @syntax.Tag::new(token_type)
    for
      tag in [
        tag,
        ..@syntax.modifiers.iter().map(modifier => tag.add(modifier)).collect(),
      ] {
      let style = @highlight.tag_style(tag)
      assert_true(style.background is Default)
      assert_true(
        style.foreground
        is (Default
        | Basic(Red | Green | Yellow | Blue | Magenta | Cyan | BrightBlack)),
      )
    }
  }
}

///|
/// Highlight `lines` of one file in `language`.
fn highlight(
  language : String,
  lines : Array[String],
) -> Array[Array[@highlight.Segment]] {
  let views = [ for line in lines => line[:] ]
  match @highlight.highlight_lines(language, views) {
    Some(highlighted) => highlighted
    None => abort("no highlighting for \{language}")
  }
}

///|
/// The text of `segments`, joined.
fn text(segments : Array[@highlight.Segment]) -> String {
  segments.map(segment => segment.text).join("")
}

///|
test "language_for_path picks the language from the file name" {
  for
    case in [
      ("src/main.mbt", Some("moonbit")),
      ("pkg.generated.mbti", Some("moonbit")),
      ("tool.MBTX", Some("moonbit")),
      ("cmd/tui/moon.pkg", Some("moon_config")),
      ("C:\\work\\moon.mod", Some("moon_config")),
      ("moon.mod.json", Some("json")),
      ("app.ts", Some("typescript")),
      ("index.mjs", Some("javascript")),
      ("README.mbt.md", Some("markdown")),
      ("site/index.htm", Some("htmlmixed")),
      ("ci.yml", Some("yaml")),
      ("Cargo.toml", Some("toml")),
      ("Makefile", None),
      ("archive.tar.gz", None),
      ("dir.mbt/README", None),
    ] {
    assert_eq(@highlight.language_for_path(case.0), case.1)
    // Every language it names is one the TUI can highlight.
    if case.1 is Some(language) {
      assert_true(@highlight.highlight_lines(language, []) is Some(_))
    }
  }
  assert_true(@highlight.highlight_lines("cobol", []) is None)
}

///|
test "highlight_lines covers each line in styled segments" {
  let line = "  let x : Int = 42 // answer"
  let highlighted = highlight("moonbit", [line, ""])
  let segments = highlighted[0]
  assert_eq(text(segments), line)
  assert_true(
    segments.contains({ text: "let", style: Style(foreground=Basic(Magenta)), }),
  )
  assert_true(
    segments.contains({ text: "Int", style: Style(foreground=Basic(Cyan)), }),
  )
  assert_true(
    segments.contains({ text: "42", style: Style(foreground=Basic(Yellow)), }),
  )
  assert_true(segments.contains({ text: "// answer", style: @style.dim, }))
  // Untagged text between tokens is one default-styled segment.
  assert_true(segments.contains({ text: " x : ", style: @style.default, }))
  assert_eq(highlighted[1], [])
}

///|
test "highlight_lines carries state from line to line" {
  let highlighted = highlight("javascript", ["/* a comment", "that ends */ x"])
  assert_eq(highlighted[1][0], { text: "that ends */", style: @style.dim, })
  // Read on its own, the same line starts outside the comment.
  assert_eq(highlight("javascript", ["that ends */"])[0], [
    { text: "that ends */", style: @style.default, },
  ])
}

///|
test "highlight_lines looks ahead to the lines that follow" {
  // A Markdown setext heading is told by the underline on the next line.
  let highlighted = highlight("markdown", ["Title", "====="])
  assert_eq(highlighted[0], [
    { text: "Title", style: Style(foreground=Basic(Magenta), bold=true), },
  ])
}

///|
test "highlight_lines draws Markdown emphasis in bold and italic" {
  let line = "a **b** *c* ***d*** **e `f` g**"
  let segments = highlight("markdown", [line])[0]
  // Only styles are added: the markers stay in the text.
  assert_eq(text(segments), line)
  let bold : @style.Style = Style(bold=true)
  let italic : @style.Style = Style(italic=true)
  assert_eq(segments, [
    { text: "a ", style: @style.default, },
    { text: "**b**", style: bold, },
    { text: " ", style: @style.default, },
    { text: "*c*", style: italic, },
    { text: " ", style: @style.default, },
    // The engine gives text that is both strong and emphasised one tag,
    // strong, and the closing `*` of the outer emphasis its own.
    { text: "***d**", style: bold, },
    { text: "*", style: italic, },
    { text: " ", style: @style.default, },
    // A code span inside strong text takes the code colour alone.
    { text: "**e ", style: bold, },
    { text: "`f`", style: Style(foreground=Basic(Green)), },
    { text: " g**", style: bold, },
  ])
  // Underscores mark emphasis as asterisks do.
  assert_eq(highlight("markdown", ["__u__ _v_"])[0], [
    { text: "__u__", style: bold, },
    { text: " ", style: @style.default, },
    { text: "_v_", style: italic, },
  ])
}

///|
test "highlight_lines draws TOML table headers as headings" {
  assert_eq(highlight("toml", ["[package]"])[0], [
    { text: "[", style: @style.default, },
    { text: "package", style: Style(foreground=Basic(Magenta), bold=true), },
    { text: "]", style: @style.default, },
  ])
}

///|
test "highlight_lines keeps characters outside the BMP whole" {
  let lines = [
    "let s = \"😀 ok\" // 🚀 done", "SELECT 'a\\😀b';", "k = \"\\😀\"", "k: \"\\😀\"",
  ]
  let highlighted = [
    ..highlight("moonbit", [lines[0]]),
    ..highlight("sql", [lines[1]]),
    ..highlight("toml", [lines[2]]),
    ..highlight("yaml", [lines[3]]),
  ]
  for index, line in lines {
    assert_eq(text(highlighted[index]), line)
  }
  assert_true(
    highlighted[0].contains({
      text: "\"😀 ok\"",
      style: Style(foreground=Basic(Green)),
    }),
  )
  assert_true(
    highlighted[0].contains({ text: "// 🚀 done", style: @style.dim, }),
  )
}

///|
test "highlight_lines survives deeply nested Markdown fences" {
  // Each ~~~md line opens a fence that embeds Markdown again. Before
  // codemirror-lang 0.3.2 every level cost a stack frame, so a reply like this
  // overflowed the stack. Past 16 levels the inner text is now left plain.
  let lines : Array[StringView] = Array::make(20000, "~~~md")
  lines.push("**bold**")
  guard @highlight.highlight_lines("markdown", lines) is Some(highlighted) else {
    fail("Markdown is highlighted")
  }
  assert_eq(highlighted.length(), 20001)
  assert_eq(text(highlighted[20000]), "**bold**")
}
