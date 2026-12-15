///|
#derive(Eq)
priv enum NativePanel {
  Tool(NativeToolPage)
  Question(ConversationQuestion)
  Toasts(NativeNotifications)
  Navigation(NativeSettingsNavigation)
  Appearance(NativeSettingsAppearance)
  Devices(NativeSettingsDevices)
  MCP(NativeSettingsMCP)
}

///|
fn Model::native_settings_form(self : Model) -> NativePanel? {
  guard !self.settings_overview else { return None }
  match self.settings_section {
    Appearance if @mobile_shell.owns(SettingsAppearance) =>
      self.native_settings_appearance().map(page => Appearance(page))
    Remote if @mobile_shell.owns(SettingsDevices) =>
      self.native_settings_devices().map(page => Devices(page))
    Connectors if @mobile_shell.owns(SettingsMCP) =>
      self.native_settings_mcp().map(page => MCP(page))
    _ => None
  }
}

///|
priv enum NativePanelAction {
  Dispatch(Msg)
  OpenAuthorization(String)
}

///|
priv struct NativePanelSnapshot {
  token : String
  data : Json
  resolve : (String, String?) -> NativePanelAction?
}

///|
/// Keep the handlers for exactly the controls published under this token.
/// In particular, a keystroke need not rebuild the entire archive or catalog.
fn NativePanel::snapshot(
  self : NativePanel,
  identity~ : String = @repo_uuid.mint(),
) -> NativePanelSnapshot {
  let token = @repo_uuid.mint()
  match self {
    Tool(page) => form_snapshot(token, page.form())
    Question(page) => {
      let form = page.card
        .native_form(page.locale, page.connected)
        .map(msg => page.message(msg))
      form_snapshot(token, form, extra={ "request": Json::string(identity) })
    }
    Toasts(page) =>
      form_snapshot(token, page.form(), extra={
        "corner": Json::string(page.corner.wire()),
      })
    Navigation(page) => {
      let sections : Array[Json] = page.sections.map(section => {
        "id": section.id(),
        "label": section.label(page.locale),
      })
      {
        token,
        data: { "token": token, "page": page.page, "sections": sections },
        resolve: (id, _) => {
          page
          .action(id)
          .map(action => Dispatch(InvokeSettingsNavigation(page, action)))
        },
      }
    }
    Appearance(page) =>
      {
        token,
        data: { "token": token, "groups": page.groups() },
        resolve: (id, _) => page.action(id).map(msg => Dispatch(msg)),
      }
    Devices(page) =>
      {
        token,
        data: ToJson::to_json(DeviceSettingsSnapshot::{
          token,
          form: page.form,
        }),
        resolve: (id, _) => {
          page.form
          .action(id)
          .map(action => Dispatch(InvokeSettingsDevice(page, action)))
        },
      }
    MCP(page) => {
      let form = page.form()
      {
        token,
        data: { "event": "state", "token": token, "form": form },
        resolve: (id, _) => {
          match form.resolve(id) {
            Some(Send(msg)) => Some(Dispatch(InvokeSettingsMCP(page, msg)))
            Some(OpenAuthorization(url)) if @preview.is_web_url(url) =>
              Some(OpenAuthorization(url))
            _ => None
          }
        },
      }
    }
  }
}

///|
fn form_snapshot(
  token : String,
  form : @mobile_shell.Form[Msg],
  extra~ : Map[String, Json] = {},
) -> NativePanelSnapshot {
  extra["token"] = Json::string(token)
  extra["items"] = Json::array(form.items)
  {
    token,
    data: Json::object(extra),
    resolve: (id, value) => form.resolve(id, value).map(msg => Dispatch(msg)),
  }
}

///|
priv suberror NativePanelUpdate {
  NativePanelUpdate(NativePanel)
}

///|
fn NativePanel::subscription(
  self : NativePanel,
  emit : @cmd.Emit[Msg],
  pending : Ref[String?],
) -> @sub.Sub {
  let (key, endpoint) = match self {
    Tool(page) => page.endpoint()
    Question(_) => ("native-questions", @mobile_shell.questions)
    Toasts(_) => ("native-notifications", @mobile_shell.notifications)
    Appearance(_) =>
      ("native-settings-appearance", @mobile_shell.settings_appearance)
    Devices(_) => ("native-settings-devices", @mobile_shell.settings_devices)
    MCP(_) => ("native-settings-mcp", @mobile_shell.settings_mcp)
    Navigation(_) =>
      ("native-settings-navigation", @mobile_shell.settings_navigation)
  }
  let domain = endpoint.domain
  @crash_page.until_crash(key, NativePanelUpdate(self), (payload, scheduler) => {
    guard payload is NativePanelUpdate(initial) else { return None }
    let mut current = initial
    let mut identity = @repo_uuid.mint()
    let mut active : NativePanelSnapshot? = None
    fn replace(next : NativePanelSnapshot?) {
      if active is Some(previous) && pending.val == Some(previous.token) {
        pending.val = None
      }
      active = next
    }
    fn hide() {
      if active is Some(_) {
        replace(None)
        @mobile_shell.state(domain, Json::null())
      }
    }
    fn show() {
      let snapshot = current.snapshot(identity~)
      replace(Some(snapshot))
      @mobile_shell.state(domain, snapshot.data)
    }
    fn perform(
      control : @mobile_shell.Control,
      finish : (@mobile_shell.Outcome) -> Unit,
    ) -> Bool {
      let { token: received, id, value, } = control
      guard pending.val is None &&
        active is Some(snapshot) &&
        snapshot.token == received &&
        (snapshot.resolve)(id, value) is Some(action) else {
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
                  guard active is Some(published) &&
                    published.token == received &&
                    @mobile_shell.allows(domain) else {
                    return false
                  }
                  match owner {
                    Tool(page) => model.native_tool_page() == Some(page)
                    Question(page) =>
                      model.conversation_question(model.chat_column()) ==
                      Some(page)
                    Toasts(page) => model.native_notifications() == Some(page)
                    Appearance(page) =>
                      model.native_settings_appearance() == Some(page)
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
        if payload is NativePanelUpdate(next) && next != current {
          // Keep a question sheet mounted across edits, but retire queued
          // input as soon as the request or its transport owner changes.
          if current is Question(old) &&
            next is Question(page) &&
            (old.owner != page.owner || !old.card.same_request(page.card)) {
            identity = @repo_uuid.mint()
          }
          current = next
          if active is Some(_) {
            show()
          }
        }
      },
    })
  })
}
