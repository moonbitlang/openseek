///|
/// Close a tab or remove an item without activating its parent on click.
pub fn close_button(
  label : String,
  on_click~ : @cmd.Cmd,
  disabled~ : Bool = false,
) -> @html.Html {
  @html.button(
    class="tab-close",
    type_="button",
    title=label,
    disabled~,
    attrs=@html.Attrs::build()
      .aria_label(label)
      .on_click(event => {
        event.stop_propagation()
        on_click
      }),
    @icons.icon(@icons.icon_close),
  )
}
