///|
pub(all) enum PickerRow {
  Compact(@cmd.Cmd, disabled~ : Bool)
  Detail(String)
}

///|
pub fn picker_row(
  name : String,
  icon : @html.Html,
  kind : PickerRow,
  selected~ : Bool,
  attrs~ : @html.Attrs,
  trailing~ : @html.Html = @html.nothing,
) -> @html.Html {
  let class = if selected { "picker-row selected" } else { "picker-row" }
  let icon = @html.span(class="picker-row-icon", icon)
  let label = @html.span(class="picker-row-name ellipsis-label", name)
  match kind {
    Compact(on_click, disabled~) =>
      @html.button(type_="button", class~, disabled~, on_click~, attrs~, [
        icon, label, trailing,
      ])
    Detail(detail) =>
      @html.div(class=class + " picker-row-detail", attrs~, [
        icon,
        label,
        @html.span(class="picker-row-path ellipsis-label", detail),
        trailing,
      ])
  }
}

///|
pub(all) enum ListMessageTone {
  Neutral
  Error
}

///|
pub fn list_message(
  message : String,
  tone~ : ListMessageTone = Neutral,
  attrs~ : @html.Attrs = @html.Attrs::build(),
) -> @html.Html {
  @html.div(
    class=match tone {
      Neutral => "list-message"
      Error => "list-message error"
    },
    attrs~,
    message,
  )
}
