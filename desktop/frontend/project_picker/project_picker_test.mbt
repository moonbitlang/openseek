// Black-box tests for the public `@project_picker` component contract.

///|
test "project picker component constructs valid Val[Html] for closed and open requests" {
  let locale = @rabbita.Val::constant(@i18n.Locale::English)
  let notice : @rabbita.Val[String?] = @rabbita.Val::constant(None)
  let closed : @rabbita.Val[@html.Html] = @project_picker.component(
    request=@rabbita.Val::constant(None),
    locale~,
    notice~,
    on_event=_ => @cmd.none,
  )
  ignore(closed)

  let req : @project_picker.OpenRequest = {
    seq: 1,
    channel: @interop.ChannelId::Local,
  }
  let opened : @rabbita.Val[@html.Html] = @project_picker.component(
    request=@rabbita.Val::constant(Some(req)),
    locale~,
    notice=@rabbita.Val::constant(Some("Cannot open folder")),
    on_event=_ => @cmd.none,
  )
  ignore(opened)
}
