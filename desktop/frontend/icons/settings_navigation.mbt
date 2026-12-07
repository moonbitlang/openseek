///|
pub fn icon_palette() -> @html.Html {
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
        d="M8 1.5a6.5 6.5 0 1 0 0 13h.5a1.5 1.5 0 0 0 1.1-2.5 1.2 1.2 0 0 1 .9-2H12a2.5 2.5 0 0 0 2.5-2.5c0-3.3-2.9-6-6.5-6Z",
      ),
      @svg.path(
        d="M4 6h.1M6 3.8h.1M9 3.8h.1M11.5 6h.1",
        attrs=@svg.Attrs::build().stroke_width("1.8"),
      ),
    ],
  )
}
