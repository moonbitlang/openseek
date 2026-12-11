///|
fn navigation_notice(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@html.Html, ConsolePage)? {
  let cloud = model.navigation.location.map_or(false, location => {
    location.target.is_cloud()
  })
  if cloud && model.account is None && model.navigation.phase is Waiting {
    return None
  }
  let (message, page) = match model.navigation.phase {
    Active => return None
    Waiting | PreparingNew =>
      (shell_text(model.locale, NavigationLoading), ConsolePage::Loading)
    Missing => {
      let text = shell_text(model.locale, NavigationMissing)
      (text, Unavailable(text))
    }
    Invalid => {
      let text = shell_text(model.locale, NavigationInvalid)
      (text, Unavailable(text))
    }
    Failed(message) => (message, Ready)
  }
  let attrs = @html.Attrs::build().aria_busy((page is Loading).to_string())
  let notice = @html.section(
    class="navigation-notice management-page",
    attrs=if page is Unavailable(_) {
      attrs.data_set("route-unavailable", "")
    } else {
      attrs
    },
    [
      @html.p(message),
      if !cloud && model.navigation.phase is (Failed(_) | Missing) {
        @rui.button(
          variant=Ghost,
          on_click=dispatch(Navigation(Retry)),
          shell_text(model.locale, NavigationRetry),
        )
      } else {
        @html.div(@html.nothing)
      },
    ],
  )
  Some((notice, page))
}
