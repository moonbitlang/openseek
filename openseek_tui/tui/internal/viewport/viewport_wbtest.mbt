///|
test "span_commands sets bold and italic before the text and resets after" {
  fn commands(style : @style.Style) -> Array[@tty.Command] {
    span_commands(Span(DisplayText("word"), style~))
  }

  assert_eq(commands(@style.default), [Print("word"), ResetStyle])
  assert_eq(commands(Style(bold=true)), [SetBold, Print("word"), ResetStyle])
  assert_eq(commands(Style(italic=true)), [SetItalic, Print("word"), ResetStyle])
  assert_eq(
    commands(
      Style(
        foreground=Basic(Magenta),
        background=Basic(Blue),
        bold=true,
        italic=true,
        underline=true,
      ),
    ),
    [
      SetForeground(Basic(Magenta)),
      SetBackground(Basic(Blue)),
      SetBold,
      SetItalic,
      SetUnderline,
      Print("word"),
      ResetStyle,
    ],
  )
}
