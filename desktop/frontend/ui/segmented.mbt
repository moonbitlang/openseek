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

///|
/// One mutually exclusive choice inside `@ui.settings_segmented`.
pub(all) struct SegmentedChoice {
  label : String
  active : Bool
  on_click : @cmd.Cmd
}

///|
/// A mutually exclusive segmented control for settings rows, styled with
/// `.settings-segmented` and announcing group/pressed semantics.
pub fn settings_segmented(
  label~ : String,
  choices : Array[SegmentedChoice],
  disabled~ : Bool = false,
  id? : String,
) -> @html.Html {
  segmented_control(
    class="settings-segmented",
    id?,
    attrs=@html.Attrs::build().role("group").aria_label(label),
    choices.map(choice => {
      segmented_option(
        active=choice.active,
        disabled~,
        on_click=choice.on_click,
        attrs=@html.Attrs::build().aria_pressed(choice.active.to_string()),
        choice.label,
      )
    }),
  )
}
