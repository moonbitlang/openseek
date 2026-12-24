///|
pub fn picker_list(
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

///|
pub fn picker_empty(title : String, detail? : String) -> @html.Html {
  @html.div(class="picker-empty", attrs=@html.Attrs::build().role("status"), [
    @html.div(class="picker-empty-title", title),
    if detail is Some(text) {
      @html.div(class="picker-empty-detail", text)
    } else {
      @html.nothing
    },
  ])
}
