///|
pub fn search_field(
  id~ : String,
  value~ : String,
  placeholder~ : String,
  label? : String,
  on_input~ : @cmd.Emit[String],
  input_type~ : @html.InputType = Text,
  disabled~ : Bool = false,
  autofocus? : Bool,
  compact~ : Bool = false,
  class~ : String = "",
  attrs? : @html.Attrs,
  input_attrs~ : @html.Attrs = @html.Attrs::build(),
  trailing? : @html.Html,
) -> @html.Html {
  let children = [
    @rui.input_group_addon(for_=id, @icons.icon(@icons.icon_search)),
    @rui.input_group_input(
      id~,
      input_type~,
      value~,
      placeholder~,
      disabled~,
      autofocus?,
      on_input~,
      attrs=input_attrs.aria_label(label.unwrap_or(placeholder)),
    ),
  ]
  if trailing is Some(control) {
    children.push(@rui.input_group_addon(align=InputInlineEnd, control))
  }
  let base = if compact { "search-field compact" } else { "search-field" }
  @rui.input_group(
    class=if class.is_empty() { base } else { "\{base} \{class}" },
    attrs?,
    children,
  )
}
