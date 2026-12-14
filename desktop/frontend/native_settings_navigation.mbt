///|
#derive(Eq)
priv struct NativeSettingsNavigation {
  account : String?
  account_epoch : Int32
  locale : @i18n.Locale
  page : String
  sections : Array[SettingsSection]
}

///|
fn Model::settings_navigation_page(self : Model) -> String? {
  guard self.settings_open && !self.is_desktop && !self.host_incompatible() else {
    return None
  }
  Some(
    if self.settings_overview {
      "overview"
    } else {
      self.settings_section.id()
    },
  )
}

///|
fn Model::native_settings_navigation(self : Model) -> NativeSettingsNavigation? {
  guard self.native_toolbar_uncovered() &&
    self.settings_navigation_page() is Some(page) else {
    return None
  }
  Some({
    account: self.account.map(account => account.user.user_id),
    account_epoch: self.account_epoch,
    locale: self.locale,
    page,
    sections: available_settings_sections(
      self.is_desktop,
      self.has_host(),
      self.account is Some(_),
    ),
  })
}

///|
priv enum SettingsNavigationAction {
  Select(SettingsSection)
  Back
  Close
}

///|
fn NativeSettingsNavigation::action(
  self : NativeSettingsNavigation,
  id : String,
) -> SettingsNavigationAction? {
  match id {
    "close" => Some(Close)
    "back" if self.page != "overview" => Some(Back)
    _ if id != self.page =>
      self.sections
      .iter()
      .find_first(section => section.id() == id)
      .map(section => Select(section))
    _ => None
  }
}

///|
#derive(Eq)
priv enum NativeSettingsComponent {
  Navigation(NativeSettingsNavigation)
  Devices(NativeSettingsDevices)
  MCP(NativeSettingsMCP)
}

///|
priv enum NativeSettingsAction {
  Dispatch(Msg)
  OpenAuthorization(String)
}

///|
fn NativeSettingsComponent::action(
  self : NativeSettingsComponent,
  id : String,
) -> NativeSettingsAction? {
  match self {
    Navigation(page) =>
      page
      .action(id)
      .map(action => Dispatch(InvokeSettingsNavigation(page, action)))
    Devices(page) =>
      page.form
      .action(id)
      .map(action => Dispatch(InvokeSettingsDevice(page, action)))
    MCP(page) =>
      match page.form().resolve(id) {
        Some(Send(msg)) => Some(Dispatch(InvokeSettingsMCP(page, msg)))
        Some(OpenAuthorization(url)) if @preview.is_web_url(url) =>
          Some(OpenAuthorization(url))
        _ => None
      }
  }
}

///|
priv struct NativeSettingsSnapshot {
  token : String
  component : NativeSettingsComponent
}

///|
impl ToJson for NativeSettingsSnapshot with fn to_json(snapshot) {
  let token = snapshot.token
  match snapshot.component {
    Navigation(nav) => {
      let sections : Array[Json] = nav.sections.map(section => {
        "id": section.id(),
        "label": section.label(nav.locale),
      })
      { "token": token, "page": nav.page, "sections": sections }
    }
    Devices(page) =>
      ToJson::to_json(DeviceSettingsSnapshot::{ token, form: page.form, })
    MCP(page) => { "event": "state", "token": token, "form": page.form() }
  }
}

///|
priv suberror NativeSettingsUpdate {
  NativeSettingsUpdate(NativeSettingsComponent)
}

///|
fn NativeSettingsComponent::subscription(
  self : NativeSettingsComponent,
  emit : @cmd.Emit[Msg],
  publish : (Json) -> Unit,
  pending : Ref[String?],
) -> @sub.Sub {
  let (key, endpoint) = match self {
    Devices(_) => ("native-settings-devices", @mobile_shell.settings_devices)
    MCP(_) => ("native-settings-mcp", @mobile_shell.settings_mcp)
    Navigation(_) =>
      ("native-settings-navigation", @mobile_shell.settings_navigation)
  }
  let domain = endpoint.domain
  @crash_page.until_crash(key, NativeSettingsUpdate(self), (payload, scheduler) => {
    guard payload is NativeSettingsUpdate(initial) else { return None }
    let mut current = initial
    let mut token : String? = None
    fn replace_token(next : String?) {
      if pending.val == token {
        pending.val = None
      }
      token = next
    }
    fn hide() {
      if token is Some(_) {
        replace_token(None)
        publish(Json::null())
      }
    }
    fn show() {
      let value = @repo_uuid.mint()
      replace_token(Some(value))
      let snapshot : NativeSettingsSnapshot = {
        token: value,
        component: current,
      }
      publish(ToJson::to_json(snapshot))
    }
    fn perform(
      control : @mobile_shell.Control,
      finish : (@mobile_shell.Outcome) -> Unit,
    ) -> Bool {
      let { token: received, id, } = control
      guard pending.val is None &&
        token == Some(received) &&
        current.action(id) is Some(action) else {
        return false
      }
      match action {
        Dispatch(msg) => {
          // Back must not run behind another action on the same dialog.
          pending.val = Some(received)
          let owner = current
          scheduler.add(
            emit(
              MobileAction(
                model => {
                  guard token == Some(received) && @mobile_shell.allows(domain) else {
                    return false
                  }
                  match owner {
                    Devices(page) =>
                      model.native_settings_devices() == Some(page)
                    Navigation(page) =>
                      model.native_settings_navigation() == Some(page)
                    MCP(page) => model.native_settings_mcp() == Some(page)
                  }
                },
                msg,
                result => {
                  // Add Device opens its Web dialog after render. Keep Back
                  // behind this action until the presentation actually changes.
                  let opening_device = msg is InvokeSettingsDevice(_, Add)
                  if (!opening_device || !(result is Completed)) &&
                    pending.val == Some(received) {
                    pending.val = None
                  }
                  finish(result)
                },
              ),
            ),
          )
        }
        // Opening the provider leaves the form active for another tap or Cancel.
        OpenAuthorization(url) => {
          let link : Json = {
            "event": "openAuthorization",
            "token": received,
            "url": url,
          }
          match @mobile_shell.event(domain, link) {
            Posted => finish(Completed)
            Unavailable => return false
            Failed => finish(Failed("delivery"))
          }
        }
      }
      true
    }
    let visible = visible => if visible { show() } else { hide() }
    let stop = endpoint.bind(perform, on_visibility=visible)
    Some({
      unload: _ => {
        stop()
        hide()
      },
      update_tagger: payload => {
        if payload is NativeSettingsUpdate(next) && next != current {
          current = next
          if token is Some(_) {
            show()
          }
        }
      },
    })
  })
}
