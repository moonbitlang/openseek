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
}

///|
fn NativeSettingsComponent::message(
  self : NativeSettingsComponent,
  id : String,
) -> Msg? {
  match self {
    Navigation(page) =>
      page.action(id).map(action => InvokeSettingsNavigation(page, action))
    Devices(page) =>
      page.form.action(id).map(action => InvokeSettingsDevice(page, action))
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
  }
}

///|
extern "js" fn listen_settings_actions(
  channel : String,
  marker : String,
  on_visibility : (Bool) -> Unit,
  perform : (String, String) -> Bool,
) -> () -> Unit =
  #|(channel, marker, onVisibility, perform) => {
  #|  // WebKit owns dialog presentation, including the Add a device dialog.
  #|  const dialogs = document.getElementsByTagName('dialog');
  #|  function exposed() {
  #|    const open = Array.from(dialogs).filter(dialog => dialog.open);
  #|    return open.length === 1 && open[0].hasAttribute(marker);
  #|  }
  #|  let visible = false;
  #|  function sync() {
  #|    const next = exposed();
  #|    if (next !== visible) { visible = next; onVisibility(next); }
  #|  }
  #|  const observer = new MutationObserver(sync);
  #|  observer.observe(document, {subtree: true, attributes: true, attributeFilter: ['open', marker]});
  #|  window[channel] = {perform: (token, id) => exposed() && perform(token, id)};
  #|  sync();
  #|  return () => { observer.disconnect(); delete window[channel]; };
  #|}

///|
priv suberror NativeSettingsUpdate {
  NativeSettingsUpdate(NativeSettingsComponent)
}

///|
fn NativeSettingsComponent::subscription(
  self : NativeSettingsComponent,
  emit : @cmd.Emit[Msg],
  publish : (String) -> Unit,
  pending : Ref[String?],
) -> @sub.Sub {
  let (channel, marker) = match self {
    Devices(_) => ("consoleSettingsDevicesV1", "data-native-settings-devices")
    Navigation(_) =>
      ("consoleSettingsNavigationV1", "data-native-settings-page")
  }
  @sub.custom_sub(channel, Local, NativeSettingsUpdate(self), (
    payload,
    scheduler,
  ) => {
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
        publish("null")
      }
    }
    fn show() {
      let value = @repo_uuid.mint()
      replace_token(Some(value))
      let snapshot : NativeSettingsSnapshot = {
        token: value,
        component: current,
      }
      publish(ToJson::to_json(snapshot).stringify())
    }
    let stop = listen_settings_actions(
      channel,
      marker,
      visible => if visible { show() } else { hide() },
      (received, id) => {
        guard pending.val is None &&
          token == Some(received) &&
          current.message(id) is Some(msg) else {
          return false
        }
        // Both controls belong to the same dialog. Back must not run behind
        // Add a device before WebKit has presented the covering dialog.
        pending.val = Some(received)
        scheduler.add(emit(msg))
        true
      },
    )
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
