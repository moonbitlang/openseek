///|
pub fn disclosure_indicator(
  expanded~ : Bool,
  class~ : String = "",
  popup~ : Bool = false,
) -> @html.Html {
  let angle = if popup {
    if expanded {
      180
    } else {
      0
    }
  } else if expanded {
    0
  } else {
    -90
  }
  @html.span(
    class=if class.is_empty() { "icon" } else { "icon " + class },
    style=["transform:rotate(\{angle}deg)"],
    attrs=@html.Attrs::build().aria_hidden("true"),
    @icons.icon_chevron_down(),
  )
}
