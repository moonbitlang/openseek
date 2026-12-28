///|
pub(all) enum ManagementSize {
  Medium
  Large
}

///|
pub(all) enum DialogScroll {
  ScrollableBody
  IndependentPanes
}

///|
pub fn[C : @html.IsChildren] management_dialog(
  id~ : String,
  title~ : String?,
  title_id? : String,
  size~ : ManagementSize,
  scroll~ : DialogScroll,
  class~ : String = "",
  body_class~ : String = "",
  heading~ : (@html.Html) -> @html.Html = title => title,
  footer~ : @html.Html = @html.nothing,
  close_label~ : String,
  show_close~ : Bool = true,
  closedby~ : String = "any",
  on_close? : @cmd.Emit[String],
  on_cancel~ : @cmd.Cmd,
  attrs~ : @html.Attrs = @html.Attrs::build(),
  content : C,
) -> @html.Html {
  let label = title_id.unwrap_or(id + "-title")
  let surface = match size {
    Medium => "dialog-size-medium"
    Large => "dialog-size-large dialog-surface"
  }
  let body = match scroll {
    ScrollableBody => "dialog-content"
    IndependentPanes => "dialog-pane-container"
  }
  @rui.dialog(
    id~,
    class="dialog-scroll-layout " + surface + " " + class,
    close_label~,
    show_close~,
    closedby~,
    on_close?,
    on_cancel~,
    attrs=attrs.aria_labelledby(label),
    if title is Some(title) {
      [
        @rui.dialog_header(heading(@rui.dialog_title(id=label, title))),
        @html.div(
          class="dialog-scroll-body " + body + " " + body_class,
          content,
        ),
        footer,
      ]
    } else {
      []
    },
  )
}
