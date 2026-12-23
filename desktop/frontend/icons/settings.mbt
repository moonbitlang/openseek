///|
pub fn icon_chip() -> @html.Html {
  @html.span(class="codicon codicon-chip", "")
}

///|
pub fn icon_vm_connect() -> @html.Html {
  @html.span(class="codicon codicon-vm-connect", "")
}

///|
pub fn icon_plug() -> @html.Html {
  @html.span(class="codicon codicon-plug", "")
}

///|
pub fn icon_settings_sliders() -> @html.Html {
  font_glyph("settings")
}

///|
pub fn icon_pulse() -> @html.Html {
  font_glyph("pulse")
}

///|
/// The codicon `graph-line` glyph from the vendored `codicon.ttf`, centered in
/// the 16×16 icon box to match the vertical alignment of SVG-sourced codicons.
pub fn icon_graph_line() -> @html.Html {
  codicon(
    "M13.525 12.897V13.677H2.561L2.171 13.287V2.324H2.995V12.897ZM11.921 4.924L7.718 9.127H7.155L5.811 7.784L2.865 10.731L2.258 10.167L5.508 6.917H6.115L7.458 8.261L11.618 4.057H12.181L13.828 5.704L13.265 6.267Z",
  )
}
