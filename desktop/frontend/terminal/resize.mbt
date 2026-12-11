// Drag-to-resize for the terminal's top seam. Like the editor resizers, the
// drag writes a CSS custom property directly instead of sending mousemove
// messages through the Rabbita model. The terminal host's ResizeObserver in
// host.mbt notices each size change and re-fits the visible xterm instance.

///|
/// The terminal and conversation each keep at least this many pixels. These
/// values mirror the two bounds in `.content.terminal-open`'s CSS clamp.
const MinTerminalHeight = 180

///|
const MinConversationHeight = 180

///|
fn terminal_resize_handle() -> @rabbita.Val[@html.Html] {
  @resize_handle.resize_handle(
    axis=@rabbita.Val::constant(@resize_handle.Row),
    class=@rabbita.Val::constant("resize-handle terminal-resize-handle"),
    on_drag=(mouse, _) => {
      guard @dom.document().query_selector(".content").to_option()
        is Some(content) else {
        return
      }
      let rect = content.get_bounding_client_rect()
      let height = @resize_handle.clamp_px(
        rect.get_bottom() - mouse.get_client_y(),
        floor=MinTerminalHeight.to_double(),
        max=rect.get_height() - MinConversationHeight.to_double(),
      )
      @resize_handle.set_root_property("--terminal-height", "\{height}px")
    },
  )
}
