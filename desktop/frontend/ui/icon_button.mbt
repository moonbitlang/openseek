///|
/// A square icon-only action button. `compact=true` uses the smaller control
/// footprint for inline headers and search fields.
pub fn[C : @html.IsChildren] icon_button(
  label : String,
  content : C,
  on_click~ : @cmd.Cmd,
  compact~ : Bool = false,
  class~ : String = "",
  id? : String,
  title? : String,
  disabled~ : Bool = false,
  attrs~ : @html.Attrs = @html.Attrs::build(),
) -> @html.Html {
  let base_class = if compact {
    "icon-button icon-button-compact"
  } else {
    "icon-button"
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
    on_click~,
    attrs=attrs.aria_label(label),
    content,
  )
}
