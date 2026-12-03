///|
/// Hand-drawn (not a codicon): a speech bubble with a fork inside it, for the
/// transcript's "fork from here" action. The bubble states which message
/// branches, so the mark stays distinct from the Git branch, worktree and
/// pull-request glyphs that mean something else in the same app.
pub fn icon_message_fork() -> @html.Html {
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
      @svg.path(
        d="M3.8 2H12.2A2.4 2.4 0 0 1 14.6 4.4V8.4A2.4 2.4 0 0 1 12.2 10.8H6.8L4.6 13.6 4.2 10.8H3.8A2.4 2.4 0 0 1 1.4 8.4V4.4A2.4 2.4 0 0 1 3.8 2Z",
      ),
      @svg.path(d="M4.9 6.4h3.2M8.1 6.4 11.4 4.4M8.1 6.4 11.4 8.4"),
    ],
  )
}
