// Drag-to-resize for the terminal's top seam. Writes `--terminal-height`
// directly via CSSOM; the terminal host's ResizeObserver in host.mbt notices
// each size change and re-fits the visible xterm instance.

///|
fn terminal_resize_handle() -> @rabbita.Val[@html.Html] {
  @resize_handle.resize_handle(
    spec=@rabbita.Val::constant(
      @resize_handle.Spec(
        axis=Row,
        container=".content",
        edge=End,
        property="--terminal-height",
        min_px=180.0,
        reserve_px=180.0,
      ),
    ),
    class=@rabbita.Val::constant("resize-handle terminal-resize-handle"),
  )
}
