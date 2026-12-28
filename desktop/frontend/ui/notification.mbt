///|
pub(all) enum NotificationKind {
  Toast(String, @cmd.Cmd)
  Progress
  Failure
}

///|
pub fn[C : @html.IsChildren] notification(
  kind : NotificationKind,
  content : C,
) -> @html.Html {
  match kind {
    Toast(title, on_click) =>
      @html.div(class="notification toast", title~, on_click~, content)
    Progress | Failure =>
      @html.div(
        class="notification",
        attrs=@html.Attrs::build().role(
          if kind is Failure {
            "alert"
          } else {
            "status"
          },
        ),
        content,
      )
  }
}
