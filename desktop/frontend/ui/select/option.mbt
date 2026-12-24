///|
/// None is an action or submenu; Some(false) reserves the same space as a check.
pub fn option_contents(
  label : String,
  description~ : String?,
  selected~ : Bool?,
  ellipsis~ : Bool = false,
) -> Array[@html.Html] {
  let suffix = if ellipsis { " ellipsis-label" } else { "" }
  let text = @html.span(class="menu-option-text", [
    @html.span(class="menu-option-label" + suffix, label),
    if description is Some(detail) {
      @html.span(class="menu-option-description" + suffix, detail)
    } else {
      @html.nothing
    },
  ])
  let check = if selected is Some(checked) {
    @html.span(
      class="menu-option-check",
      if checked {
        @rui.ui_check_icon()
      } else {
        @html.nothing
      },
    )
  } else {
    @html.nothing
  }
  [text, check]
}
