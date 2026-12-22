///|
#derive(Eq)
priv enum AccountGate {
  Checking
  Retry(@account_failure.Failure)
  GuestUnavailable
  SignIn
}

///|
#derive(Eq)
priv enum DeviceGate {
  Account(AccountGate)
  LinkRequired
  Incompatible
  CheckingRoster
  RosterFailed(@account_failure.Failure)
  Connecting(String)
  Offline(String)
  Missing
}

///|
#derive(Eq)
priv struct DeviceAccess {
  state : DeviceGate
  // A failed account or sign-out request must stay readable even while the roster loads.
  notice : @account_failure.Failure?
}

///|
priv enum AccessGate {
  Cloud(AccountGate)
  Device(DeviceAccess)
}

///|
fn Model::cloud_account_gate(self : Model) -> AccountGate {
  match self.account_controls.error {
    Some(failure) => AccountGate::Retry(failure)
    None if !self.account_checked => Checking
    None if self.account_controls.guest_unavailable => GuestUnavailable
    None => SignIn
  }
}

///|
fn ConsoleState::device_access_gate(
  self : ConsoleState,
  account_error : @account_failure.Failure?,
  host_incompatible~ : Bool,
  selected_device? : Device,
) -> DeviceAccess {
  let notice = match self.access_error {
    Some(_) as error => error
    None => account_error
  }
  let state : DeviceGate = if self.page_device is None {
    LinkRequired
  } else {
    match self.auth {
      AuthChecking =>
        match notice {
          Some(failure) => Account(Retry(failure))
          None => Account(Checking)
        }
      AuthSignedOut => Account(SignIn)
      AuthSignedIn(..) if host_incompatible => Incompatible
      AuthSignedIn(..) =>
        match self.roster_sync {
          RosterLoading | RosterRefreshing => CheckingRoster
          RosterFailed(failure) => RosterFailed(failure)
          RosterReady =>
            match selected_device {
              Some(device) if device.is_online() => Connecting(device.name)
              Some(device) => Offline(device.name)
              None => Missing
            }
        }
    }
  }
  { state, notice, }
}

///|
fn AccessGate::page(self : AccessGate) -> ConsolePage {
  match self {
    Cloud(account) | Device({ state: Account(account), .. }) =>
      match account {
        Checking => Checking
        SignIn | GuestUnavailable => SignIn
        Retry(_) => Ready
      }
    Device({ state: CheckingRoster | Connecting(_), notice: None, }) => Checking
    Device(_) => Ready
  }
}

///|
fn AccountGate::cloud_view(
  self : AccountGate,
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> @html.Html {
  let locale = model.locale
  let title = match self {
    GuestUnavailable => shell_text(locale, GuestUnavailableTitle)
    Checking | Retry(_) | SignIn =>
      @sidebar_messages.text(locale, CloudSignInHint)
  }
  let children : Array[@html.Html] = [
    @html.div(class="empty-badge", [@icons.icon(@icons.icon_logo)]),
    @html.h2(class="empty-title", title),
    match self {
      Retry(failure) =>
        @html.fragment([
          @html.p(class="empty-detail", failure.text(locale)),
          @rui.button(
            variant=Default,
            on_click=dispatch(AccountRetryClicked),
            shell_text(locale, TryAgain),
          ),
        ])
      Checking =>
        @html.p(class="empty-detail", shell_text(locale, CheckingSignIn))
      GuestUnavailable =>
        @html.fragment([
          @html.p(
            class="empty-detail",
            shell_text(locale, GuestUnavailableDetail),
          ),
          @rui.button(
            variant=Default,
            attrs=@html.Attrs::build().data_set("console-action", "sign-in"),
            on_click=dispatch(RemoteConnectClicked),
            shell_text(locale, SignInLabel),
          ),
        ])
      SignIn =>
        @rui.button(
          variant=Default,
          attrs=@html.Attrs::build().data_set("console-action", "sign-in"),
          on_click=dispatch(RemoteConnectClicked),
          shell_text(locale, SignInLabel),
        )
    },
  ]
  if model.show_app_downloads() {
    children.push(
      @html.section(
        class="cloud-home-downloads",
        attrs=@html.Attrs::build().aria_label(
          @sidebar_messages.text(locale, DownloadApps),
        ),
        model.downloads.list(locale),
      ),
    )
  }
  @html.section(
    class="cloud-home management-page",
    attrs=@html.Attrs::build().aria_busy((self is Checking).to_string()),
    [@html.div(class="empty", children), cloud_icp_filing_view(model)],
  )
}

///|
fn DeviceAccess::web_view(
  self : DeviceAccess,
  dispatch : @cmd.Emit[Msg],
  console : ConsoleState,
  locale : @i18n.Locale,
  mobile_page~ : Bool,
) -> @html.Html {
  let card : Array[@html.Html] = []
  match self.state {
    Account(Checking) => card.push(@html.p(shell_text(locale, CheckingSignIn)))
    Account(Retry(failure)) => {
      card.push(@html.p(failure.text(locale)))
      card.push(
        @rui.button(
          variant=Default,
          on_click=dispatch(Console(RefreshClicked)),
          shell_text(locale, TryAgain),
        ),
      )
    }
    Account(SignIn | GuestUnavailable) => {
      card.push(@html.h2(shell_text(locale, SignInLabel)))
      card.push(@html.p(shell_text(locale, BrowserAccess)))
      card.push(
        @html.a(
          class="portal-button-link",
          href=console.login_url(),
          escape=true,
          shell_text(locale, SignInLabel),
        ),
      )
    }
    LinkRequired => {
      card.push(@html.h2(shell_text(locale, DeviceLinkRequired)))
      card.push(@html.p(shell_text(locale, DeviceLinkDescription)))
    }
    Incompatible => {
      card.push(@html.h2(shell_text(locale, DeviceUnavailable)))
      card.push(@html.p(shell_text(locale, HostIncompatibleNotice)))
    }
    CheckingRoster => card.push(@html.p(shell_text(locale, CheckingDevice)))
    RosterFailed(failure) => {
      card.push(@html.h2(shell_text(locale, CannotLoadDevice)))
      card.push(@html.p(failure.text(locale)))
      card.push(
        @rui.button(
          variant=Default,
          on_click=dispatch(Console(RefreshClicked)),
          shell_text(locale, TryAgain),
        ),
      )
    }
    Connecting(name) => {
      card.push(@html.h2(dynamic_text(locale, DConnecting(name))))
      card.push(@html.p(shell_text(locale, WaitingConnection)))
    }
    Offline(name) => {
      card.push(@html.h2(dynamic_text(locale, DOffline(name))))
      card.push(@html.p(shell_text(locale, BringOnline)))
    }
    Missing => {
      card.push(@html.h2(shell_text(locale, DeviceUnavailable)))
      card.push(@html.p(shell_text(locale, DeviceNotInAccount)))
    }
  }
  if self.state is (Connecting(_) | Offline(_) | Missing) {
    card.push(
      @rui.button(
        variant=Default,
        on_click=dispatch(Console(RefreshClicked)),
        shell_text(locale, RefreshLabel),
      ),
    )
  }
  if console.auth is AuthSignedIn(..) {
    card.push(
      @rui.button(
        variant=Outline,
        attrs=@html.Attrs::build().data_set("console-action", "sign-out"),
        disabled=console.busy,
        on_click=dispatch(Console(SignOutClicked)),
        if console.busy {
          shell_text(locale, SigningOut)
        } else {
          shell_text(locale, SignOutLabel)
        },
      ),
    )
    if mobile_page && console.page_device is Some(_) {
      card.push(
        @html.a(
          class="portal-button-link",
          href="/cloud",
          escape=true,
          shell_text(locale, BackToCloudChats),
        ),
      )
    }
    if self.notice is Some(failure) {
      card.push(@html.p(failure.text(locale)))
    }
  }
  @html.section(
    class="portal",
    attrs=@html.Attrs::build().aria_busy(
      (AccessGate::Device(self).page() is Checking).to_string(),
    ),
    [
      @html.div(class="portal-inner", [
        @html.header(class="portal-header", [@html.h1("MoonBit 365")]),
        @html.div(class="portal-card gate-card", card),
      ]),
    ],
  )
}
