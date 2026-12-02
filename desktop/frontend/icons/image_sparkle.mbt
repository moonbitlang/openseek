///|
/// Hand-drawn (not a codicon): a picture frame holding a sun and a ridge, with
/// a sparkle in the frame's scooped top-right corner, for an image-generation
/// call. The image carries the tool's subject; the sparkle alone would read as
/// generic AI.
pub fn icon_image_sparkle() -> @html.Html {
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
        d="M8.731 3H3.3A1.9 1.9 0 0 0 1.4 4.9V10.9A1.9 1.9 0 0 0 3.3 12.8H8.9A1.9 1.9 0 0 0 10.8 10.9V7.02A4 4 0 0 1 8.731 3Z",
      ),
      @svg.path(d="M2.9 11.9 5.8 8.3 9.5 11.9"),
      @svg.path(
        attrs=@svg.Attrs::build().fill("currentColor"),
        d="M4.5 5A1 1 0 0 1 4.5 7A1 1 0 0 1 4.5 5Z",
      ),
      @svg.path(
        attrs=@svg.Attrs::build().fill("currentColor"),
        d="M12.7 1.2Q13.39 2.81 15 3.5Q13.39 4.19 12.7 5.8Q12.01 4.19 10.4 3.5Q12.01 2.81 12.7 1.2Z",
      ),
    ],
  )
}
