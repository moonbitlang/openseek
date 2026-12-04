///|
/// Visual emphasis for labeled action buttons (`@ui.button` / `@ui.button_link`).
pub(all) enum ButtonVariant {
  Plain
  Secondary
  Primary
  Danger
}

///|
fn button_class_name(
  variant : ButtonVariant,
  compact : Bool,
  extra : String,
) -> String {
  let base = match variant {
    Plain => "button"
    Secondary => "button secondary"
    Primary => "button primary"
    Danger => "button danger"
  }
  let sized = if compact { base + " compact" } else { base }
  if extra.is_empty() {
    sized
  } else {
    sized + " " + extra
  }
}

///|
/// A labeled action button backed by `.button` styles in `desktop/styles/buttons.css`.
pub fn[C : @html.IsChildren] button(
  variant~ : ButtonVariant = Plain,
  compact~ : Bool = false,
  class~ : String = "",
  id? : String,
  title? : String,
  type_~ : String = "button",
  disabled? : Bool,
  on_click? : @cmd.Cmd,
  attrs? : @html.Attrs,
  content : C,
) -> @html.Html {
  @html.button(
    class=button_class_name(variant, compact, class),
    id?,
    title?,
    type_~,
    disabled?,
    on_click?,
    attrs?,
    content,
  )
}

///|
/// An anchor link styled as a labeled action button (`.button`).
pub fn[C : @html.IsChildren] button_link(
  variant~ : ButtonVariant = Plain,
  compact~ : Bool = false,
  class~ : String = "",
  id? : String,
  title? : String,
  href~ : String,
  target? : @html.Target,
  rel? : String,
  escape? : Bool,
  attrs? : @html.Attrs,
  content : C,
) -> @html.Html {
  @html.a(
    class=button_class_name(variant, compact, class),
    id?,
    title?,
    href~,
    target?,
    rel?,
    escape?,
    attrs?,
    content,
  )
}

///|
/// A compact inline ghost toolbar button (`.ghost-control`) shared by
/// composer toolbar triggers and lightweight inline controls.
pub fn[C : @html.IsChildren] ghost_control(
  active~ : Bool = false,
  open~ : Bool = false,
  class~ : String = "",
  id? : String,
  title? : String,
  disabled? : Bool,
  on_click? : @cmd.Cmd,
  attrs? : @html.Attrs,
  content : C,
) -> @html.Html {
  let parts : Array[String] = ["ghost-control"]
  if !class.is_empty() {
    parts.push(class)
  }
  if active {
    parts.push("on")
  }
  if open {
    parts.push("open")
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
