///|
/// A circled terminal prompt for the Codex settings heading.
pub fn icon_terminal_circle() -> @html.Html {
  @svg.svg(
    width=16,
    height=16,
    view_box="0 0 16 16",
    attrs=@svg.Attrs::build()
      .fill("none")
      .stroke("currentColor")
      .stroke_width("1.2")
      .stroke_linecap("round")
      .stroke_linejoin("round"),
    [
      @svg.path(d="M8 1.4a6.6 6.6 0 1 1 0 13.2 6.6 6.6 0 1 1 0-13.2Z"),
      @svg.path(d="m4.8 6.3 1.7 1.7-1.7 1.7M8.6 9.7h2.6"),
    ],
  )
}
