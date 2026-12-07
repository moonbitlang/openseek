///|
/// Visual emphasis for compact segmented controls (`@ui.segmented_control`).
/// - `Surface`: subtle track with a raised surface pill for the active item.
/// - `Tinted`: bordered track with an accent-tinted active item.
pub(all) enum SegmentedVariant {
  Surface
  Tinted
}

///|
/// A compact segmented toggle group backed by `.segmented-control` in
/// `desktop/styles/buttons.css`.
pub fn[C : @html.IsChildren] segmented_control(
  variant~ : SegmentedVariant = Surface,
  class~ : String = "",
  id? : String,
  attrs? : @html.Attrs,
  content : C,
) -> @html.Html {
  let base = match variant {
    Surface => "segmented-control"
    Tinted => "segmented-control segmented-tinted"
  }
  let full_class = if class.is_empty() { base } else { base + " " + class }
  @html.div(class=full_class, id?, attrs?, content)
}

///|
/// One interactive segment inside a `@ui.segmented_control`.
/// Preserves caller-supplied semantic classes and ARIA attributes (`aria-pressed`
/// for button groups or `role="tab"` + `aria-selected` for tab strips).
pub fn[C : @html.IsChildren] segmented_option(
  active~ : Bool = false,
  class~ : String = "",
  id? : String,
  title? : String,
  disabled? : Bool,
  on_click? : @cmd.Cmd,
  attrs? : @html.Attrs,
  content : C,
) -> @html.Html {
  let parts : Array[String] = ["segmented-option"]
  if !class.is_empty() {
    parts.push(class)
  }
  if active {
    parts.push("active")
  }
  @html.button(
    class=parts.join(" "),
    id?,
    title?,
    type_="button",
    disabled?,
    on_click?,
    attrs?,
    content,
  )
}
