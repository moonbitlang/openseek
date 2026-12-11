///|
priv struct NavigationNotice {
  message : String
  page : ConsolePage
  can_retry : Bool
}

///|
fn Model::navigation_notice(model : Model) -> NavigationNotice? {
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
  Some({
    message,
    page,
    can_retry: !cloud && model.navigation.phase is (Failed(_) | Missing),
  })
}

///|
fn NavigationNotice::web_view(
  self : NavigationNotice,
  dispatch : @cmd.Emit[Msg],
  locale : @i18n.Locale,
) -> @html.Html {
  let attrs = @html.Attrs::build().aria_busy((self.page is Loading).to_string())
  @html.section(
    class="navigation-notice management-page",
    attrs=if self.page is Unavailable(_) {
      attrs.data_set("route-unavailable", "")
    } else {
      attrs
    },
    [
      @html.p(self.message),
      if self.can_retry {
        @rui.button(
          variant=Ghost,
          on_click=dispatch(Navigation(Retry)),
          shell_text(locale, NavigationRetry),
        )
      } else {
        @html.div(@html.nothing)
      },
    ],
  )
}
