///|
fn picker_list(
  heading : String,
  count : String,
  attrs~ : @html.Attrs,
  rows : Array[@html.Html],
) -> @html.Html {
  @html.div(class="picker-browser", [
    @html.div(class="picker-list", attrs~, [
      @html.div(class="picker-list-heading", [
        @html.span(heading),
        @html.span(class="picker-list-count", count),
      ]),
      @html.div(class="picker-list-rows", rows),
    ]),
  ])
}
