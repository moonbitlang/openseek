///|
#derive(Eq)
priv enum NativeRecovery {
  AccountError(String)
  Device(DeviceAccess, signed_in~ : Bool, busy~ : Bool, home~ : Bool)
  RouteError(String, retry~ : Bool, generation~ : Int32)
  ChatError(String, retry~ : Bool, generation~ : Int32)
  Project(@interop.ChannelId, ready~ : Bool, empty~ : Bool)
}

///|
fn Model::native_recovery(self : Model, column : ChatColumn) -> NativeRecovery? {
  if !(column is Access(Device(_))) || self.navigation.phase is Invalid {
    if self.navigation_notice() is Some(notice) {
      return if notice.page is Ready {
        Some(
          RouteError(
            notice.message,
            retry=notice.can_retry,
            generation=self.chat_navigation_generation,
          ),
        )
      } else {
        None
      }
    }
  }
  match column {
    Access(Cloud(Retry(failure))) =>
      Some(AccountError(failure.text(self.locale)))
    Access(Device(access) as gate) if gate.page() is Ready =>
      Some(
        Device(
          access,
          signed_in=self.console.auth is AuthSignedIn(..),
          busy=self.console.busy,
          home=self.console.page_device is Some(_),
        ),
      )
    LoadFailed(message~, retry~) =>
      Some(
        ChatError(message, retry~, generation=self.chat_navigation_generation),
      )
    Onboarding =>
      Some(
        Project(
          self.focused,
          ready=self.bridge_state() is Connected,
          empty=self.focused_device() is Some(d) && d.workspaces.is_empty(),
        ),
      )
    _ => None
  }
}

///|
fn NativeRecovery::form(
  self : NativeRecovery,
  locale : @i18n.Locale,
) -> @mobile_shell.Form[Msg] {
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  match self {
    AccountError(message) => {
      form.text(@sidebar_messages.text(locale, CloudSignInHint), detail=message)
      form.button("retry", shell_text(locale, TryAgain), AccountRetryClicked)
    }
    Device(access, signed_in~, busy~, home~) => {
      match access.state {
        Account(Retry(failure)) | RosterFailed(failure) => {
          form.text(
            shell_text(locale, CannotLoadDevice),
            detail=failure.text(locale),
          )
          form.button(
            "retry",
            shell_text(locale, TryAgain),
            Console(RefreshClicked),
          )
        }
        LinkRequired =>
          form.text(
            shell_text(locale, DeviceLinkRequired),
            detail=shell_text(locale, DeviceLinkDescription),
          )
        Incompatible =>
          form.text(
            shell_text(locale, DeviceUnavailable),
            detail=shell_text(locale, HostIncompatibleNotice),
          )
        CheckingRoster => form.text(shell_text(locale, CheckingDevice))
        Connecting(name) =>
          form.text(
            dynamic_text(locale, DConnecting(name)),
            detail=shell_text(locale, WaitingConnection),
          )
        Offline(name) =>
          form.text(
            dynamic_text(locale, DOffline(name)),
            detail=shell_text(locale, BringOnline),
          )
        Missing =>
          form.text(
            shell_text(locale, DeviceUnavailable),
            detail=shell_text(locale, DeviceNotInAccount),
          )
        Account(_) => ()
      }
      if access.state is (Connecting(_) | Offline(_) | Missing) {
        form.button(
          "refresh",
          shell_text(locale, RefreshLabel),
          Console(RefreshClicked),
        )
      }
      if signed_in {
        if home {
          form.button(
            "cloud",
            shell_text(locale, BackToCloudChats),
            Navigation(CloudHome),
          )
        }
        form.button(
          "signOut",
          shell_text(locale, if busy { SigningOut } else { SignOutLabel }),
          Console(SignOutClicked),
          enabled=!busy,
          danger=true,
        )
        if access.notice is Some(failure) {
          form.text(failure.text(locale), error=true)
        }
      }
    }
    RouteError(message, retry~, ..) => {
      form.text(message)
      if retry {
        form.button(
          "retry",
          shell_text(locale, NavigationRetry),
          Navigation(Retry),
        )
      }
    }
    ChatError(message, retry~, ..) => {
      form.text(shell_text(locale, CannotLoadConversation), detail=message)
      if retry {
        form.button(
          "retry",
          shell_text(locale, RetryLabel),
          RetrySelectedConversation,
        )
      }
    }
    Project(channel, ready~, empty~) => {
      form.text(
        shell_text(locale, OpenProject),
        detail=shell_text(
          locale,
          if !ready {
            ConnectingDevice
          } else if empty {
            ProjectOnboarding
          } else {
            OpeningChat
          },
        ),
      )
      if ready && empty {
        form.button("add", shell_text(locale, AddProject), PickProject(channel))
      }
    }
  }
  form
}
