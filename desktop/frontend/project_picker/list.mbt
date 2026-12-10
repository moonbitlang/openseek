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
pub fn picker_row(
  name : String,
  icon : @html.Html,
  selected~ : Bool,
  disabled~ : Bool,
  on_click~ : @cmd.Cmd,
  attrs~ : @html.Attrs,
  trailing~ : @html.Html = @html.nothing,
) -> @html.Html {
  @html.button(
    class=if selected { "picker-row selected" } else { "picker-row" },
    type_="button",
    disabled~,
    on_click~,
    attrs~,
    [
      @html.span(class="picker-row-icon", icon),
      @html.span(class="picker-row-name", name),
      trailing,
    ],
  )
}
