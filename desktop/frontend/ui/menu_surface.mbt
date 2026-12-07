///|
/// A floating menu or popover shell backed by `.menu-surface` in
/// `desktop/styles/menu.css`, ensuring consistent border, concentric radius,
/// surface background, and elevation across popovers.
pub fn[C : @html.IsChildren] menu_surface(
  class~ : String = "",
  id? : String,
  attrs? : @html.Attrs,
  content : C,
) -> @html.Html {
  let full_class = if class.is_empty() {
    "menu-surface"
  } else {
    "menu-surface " + class
  }
  @html.div(class=full_class, id?, attrs?, content)
}
