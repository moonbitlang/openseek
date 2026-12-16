///|
/// Rows own only the triggers. Both gestures open the same sidebar menu.
pub fn row_context(
  menu : @menu.Menu[String],
  target : String,
  open~ : Bool,
  content : @html.Html,
) -> @html.Html {
  let element_id = target + ":context-trigger"
  @html.div(
    id=element_id,
    class="sidebar-context-trigger",
    attrs=menu.context_attrs(target~, element_id~, open~),
    content,
  )
}

///|
pub fn row_button(
  menu : @menu.Menu[String],
  target : String,
  label : String,
  open~ : Bool,
  class~ : String,
  icon : @html.Html,
) -> @html.Html {
  let element_id = target + ":actions-trigger"
  @rui.button(
    variant=Ghost,
    size=IconXs,
    id=element_id,
    class~,
    title=label,
    slot="dropdown-menu-trigger",
    attrs=menu.trigger_attrs(
      target~,
      element_id~,
      open~,
      align=End,
      attrs=@html.Attrs::build().aria_label(label),
    ),
    on_click=menu.toggle(target~, element_id~, align=End),
    icon,
  )
}
