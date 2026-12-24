///|
pub(all) enum IconButtonSize {
  Regular
  Compact
  Action
  Inline
}

///|
/// An explicit size takes precedence over the `compact` shorthand.
pub fn[C : @html.IsChildren] icon_button(
  label : String,
  content : C,
  on_click? : @cmd.Cmd,
  size? : IconButtonSize,
  compact~ : Bool = false,
  class~ : String = "",
  id? : String,
  title? : String,
  disabled~ : Bool = false,
  attrs~ : @html.Attrs = @html.Attrs::build(),
) -> @html.Html {
  let base_class = match
    size.unwrap_or(if compact { Compact } else { Regular }) {
    Regular => "icon-button"
    Compact => "icon-button icon-button-compact"
    Action => "icon-button icon-button-action"
    Inline => "icon-button icon-button-inline"
  }
  let full_class = if class.is_empty() {
    base_class
  } else {
    base_class + " " + class
  }
  @html.button(
    class=full_class,
    id?,
    type_="button",
    title=title.unwrap_or(label),
    disabled~,
    on_click?,
    attrs=attrs.aria_label(label),
    content,
  )
}
