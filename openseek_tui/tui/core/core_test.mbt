///|
test "input doc renders prompt prefixes" {
  inspect(
    @doc.ToDoc::to_doc(@core.TranscriptItem::Input(Prompt("hello\nworld")))
    .layout(width=20)
    .map(line => line.text())
    .join("|"),
    content=(
      #|❯ hello|  world
    ),
  )
  inspect(
    @doc.ToDoc::to_doc(@core.TranscriptItem::Input(Command("pwd")))
    .layout(width=20)
    .map(line => line.text())
    .join("|"),
    content="$ pwd",
  )
  inspect(
    @doc.ToDoc::to_doc(@core.TranscriptItem::Input(Notice("job bg-1 finished")))
    .layout(width=20)
    .map(line => line.text())
    .join("|"),
    content="⚙ job bg-1 finished",
  )
}

///|
test "transcript response renders bullet and continuation prefix" {
  inspect(
    @doc.ToDoc::to_doc(@core.TranscriptItem::Response("hello\nworld"))
    .layout(width=20)
    .map(line => line.text())
    .join("|"),
    content=(
      #|⏺ hello|  world
    ),
  )
}

///|
test "transcript notice renders a ↻ marker with tool-style detail lines" {
  inspect(
    @doc.ToDoc::to_doc(
      @core.TranscriptItem::Notice(
        ToolCall(@doc.Text::plain("runtime notice"), details=[
          @doc.Text::plain("plan reminder"),
          @doc.Text::plain("run tests"),
        ]),
      ),
    )
    .layout(width=40)
    .map(line => line.text())
    .join("|"),
    content=(
      #|↻ runtime notice|  └ plan reminder|    run tests
    ),
  )
}

///|
test "transcript tool call renders detail texts without caller-side joining" {
  inspect(
    @doc.ToDoc::to_doc(
      @core.TranscriptItem::ToolCall(
        ToolCall(@doc.Text::plain("Ran moon test"), status=Completed, details=[
          @doc.Text::plain("one"),
          @doc.Text::plain("two\nthree"),
        ]),
      ),
    )
    .layout(width=40)
    .map(line => line.text())
    .join("|"),
    content=(
      #|⏺ Ran moon test|  └ one|    two|    three
    ),
  )
}

///|
test "transcript response colours Markdown and keeps its text" {
  let content =
    // language = markdown
    #|# Plan
    #|Read [the docs](https://example.com) and run `moon test`.
    #|
    #|```moonbit
    #|let x : Int = 1 // c
    #|```
  let lines = @doc.ToDoc::to_doc(@core.TranscriptItem::Response(content)).layout(
    width=80,
  )
  inspect(
    lines.map(line => line.text()).join("|"),
    content=(
      #|⏺ # Plan|  Read [the docs](https://example.com) and run `moon test`.|  |  ```moonbit|  let x : Int = 1 // c|  ```
    ),
  )
  // The style of the span on `row` whose text is `text`.
  fn style(row : Int32, text : String) -> @style.Style? {
    lines[row]
    .spans()
    .iter()
    .find_first(span => span.text() == text)
    .map(span => span.style())
  }

  assert_eq(style(0, "⏺ "), Some(@style.dim))
  assert_eq(
    style(0, "# Plan"),
    Some(Style(foreground=Basic(Magenta), bold=true)),
  )
  assert_eq(
    style(1, "[the docs]"),
    Some(Style(foreground=Basic(Blue), underline=true)),
  )
  assert_eq(style(1, "`moon test`"), Some(Style(foreground=Basic(Green))))
  // A fenced block is coloured in the language its fence names.
  assert_eq(style(4, "let"), Some(Style(foreground=Basic(Magenta))))
  assert_eq(style(4, "// c"), Some(@style.dim))
}

///|
test "transcript response draws Markdown emphasis in bold and italic" {
  let content = "Do **this exact task** and *only* that."
  let lines = @doc.ToDoc::to_doc(@core.TranscriptItem::Response(content)).layout(
    width=80,
  )
  // The text is unchanged: the markers stay visible.
  inspect(
    lines.map(line => line.text()).join("|"),
    content="⏺ Do **this exact task** and *only* that.",
  )
  let bold : @style.Style = Style(bold=true)
  let italic : @style.Style = Style(italic=true)
  assert_eq(lines[0].spans().map(span => (span.text(), span.style())), [
    ("⏺ ", @style.dim),
    ("Do ", @style.default),
    ("**this exact task**", bold),
    (" and ", @style.default),
    ("*only*", italic),
    (" that.", @style.default),
  ])
  // Wrapped across lines, a strong phrase stays bold on each line.
  let narrow = @doc.ToDoc::to_doc(@core.TranscriptItem::Response(content)).layout(
    width=14,
  )
  let styled : Array[String] = []
  for line in narrow {
    for span in line.spans() {
      if span.style() == bold {
        styled.push(span.text())
      }
    }
  }
  assert_eq(styled.join(""), "**this exact task**")
  assert_true(styled.length() > 1)
}
