///|
fn language_options(locale : @i18n.Locale) -> Array[@select.SettingOption] {
  [
    { value: "system", label: @settings.text(locale, System), },
    { value: "en", label: "English", },
    { value: "zh-Hans", label: "简体中文", },
    { value: "zh-Hant", label: "繁體中文", },
    { value: "ja", label: "日本語", },
    { value: "es", label: "Español", },
  ]
}

///|
fn notification_options(locale : @i18n.Locale) -> Array[@select.SettingOption] {
  [
    { value: "bottom-right", label: @settings.text(locale, BottomRight), },
    { value: "bottom-left", label: @settings.text(locale, BottomLeft), },
    { value: "top-right", label: @settings.text(locale, TopRight), },
    { value: "top-left", label: @settings.text(locale, TopLeft), },
  ]
}

///|
#derive(Eq)
priv struct NativeGeneral {
  login : String
  controls : AccountControls
  busy : Bool
  display : DisplayPreferences
  followup : FollowupBehavior?
}

///|
fn native_followup(
  form : @mobile_shell.Form[Msg],
  locale : @i18n.Locale,
  behavior : FollowupBehavior,
  enabled~ : Bool = true,
) -> Unit {
  form.picker(
    "followup",
    @settings.text(locale, Followup),
    if behavior is FollowupSteer {
      "steer"
    } else {
      "queue"
    },
    [
      ("steer", @settings.text(locale, Steer)),
      ("queue", @settings.text(locale, Queue)),
    ],
    value => FollowupBehaviorChanged(value),
    enabled~,
    detail=@settings.text(locale, FollowupDescription),
  )
}

///|
fn NativeGeneral::form(
  self : NativeGeneral,
  locale : @i18n.Locale,
) -> @mobile_shell.Form[Msg] {
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  fn text(key : @settings.Message) -> String {
    @settings.text(locale, key)
  }
  form.section(text(AccountTitle))
  form.text(self.login, detail=text(SignedIn))
  match self.controls.deletion {
    Idle => {
      let enabled = !self.controls.connecting && !self.busy
      form.button(
        "signOut",
        text(SignOut),
        RemoteDisconnectClicked,
        enabled~,
        danger=true,
      )
      form.button(
        "deleteAccount",
        text(DeleteAccount),
        AccountDeletion(Open),
        enabled~,
        danger=true,
      )
    }
    Confirming(error~, ..) => {
      form.text(text(DeleteAccount), detail=text(DeleteAccountWarning))
      if error is Some(failure) {
        form.text(failure.text(locale), error=true)
      }
      form.button(
        "confirmDeleteAccount",
        text(DeleteAccount),
        AccountDeletion(Confirm),
        danger=true,
      )
      form.button("cancelDeleteAccount", text(Cancel), AccountDeletion(Cancel))
    }
    Deleting(..) => {
      form.text(text(DeleteAccount), detail=text(DeleteAccountWarning))
      form.button(
        "confirmDeleteAccount",
        text(DeletingAccount),
        AccountDeletion(Confirm),
        enabled=false,
        danger=true,
      )
    }
  }
  if self.controls.error is Some(error) {
    form.text(error.text(locale), error=true)
  }
  form.section(text(Preferences))
  form.picker(
    "language",
    text(Language),
    self.display.language.wire(),
    language_options(locale).map(o => (o.value, o.label)),
    value => LanguageChanged(value, browser_languages()),
    detail=text(LanguageDescription),
  )
  if self.followup is Some(value) {
    native_followup(form, locale, value)
  }
  form.picker(
    "notifications",
    text(NotificationCorner),
    self.display.notification_corner.wire(),
    notification_options(locale).map(o => (o.value, o.label)),
    value => NotificationCornerChanged(value),
    detail=text(NotificationDescription),
  )
  if @mobile_shell.owns(NativePush) {
    self.controls.native_push.settings(form, locale)
    return form
  }
  match self.controls.web_push {
    Checking | Unavailable | Unsupported => ()
    Blocked =>
      form.toggle(
        "push",
        text(PushNotifications),
        false,
        WebPush(TurnOn),
        enabled=false,
        detail=text(PushNotificationsBlocked),
      )
    Working(on~, ..) => {
      form.toggle(
        "push",
        text(PushNotifications),
        on,
        WebPush(TurnOn),
        enabled=false,
        detail=text(PushNotificationsDescription),
      )
      if on {
        form.button(
          "test",
          text(SendTestNotification),
          WebPush(SendTest),
          enabled=false,
        )
      }
    }
    Off(error~, ..) => {
      form.toggle(
        "push",
        text(PushNotifications),
        false,
        WebPush(TurnOn),
        detail=text(PushNotificationsDescription),
      )
      if error is Some(message) {
        form.text(message, error=true)
      }
    }
    On(error~, tested~, ..) => {
      form.toggle(
        "push",
        text(PushNotifications),
        true,
        WebPush(TurnOff),
        detail=text(
          if tested {
            TestNotificationSent
          } else {
            PushNotificationsDescription
          },
        ),
      )
      form.button("test", text(SendTestNotification), WebPush(SendTest))
      if error is Some(message) {
        form.text(message, error=true)
      }
    }
  }
  form
}

///|
fn NativePushState::settings(
  self : NativePushState,
  form : @mobile_shell.Form[Msg],
  locale : @i18n.Locale,
) -> Unit {
  fn text(key : @settings.Message) -> String {
    @settings.text(locale, key)
  }
  form.section(text(SystemNotifications))
  let busy = self.device is Registering || self.phase is Sending(_, _, _)
  let ready = self.device is Ready(..)
  let registered = self.phase
    is (Registered(..)
    | Sending(Test, _, _)
    | Sending(Remove, _, _)
    | PushFailed(Remove, _)) ||
    (self.phase is PushFailed(Test, status) && !(status is Some(404 | 410)))
  let detail = match (self.device, self.phase) {
    (Blocked, _) => text(SystemNotificationsBlocked)
    (_, Registered(tested=true)) => text(PushAccepted)
    _ => text(TaskNotificationsDescription)
  }
  form.toggle(
    "push",
    text(TaskNotifications),
    ready,
    if ready {
      NativePush(Request(Remove))
    } else {
      NativePush(Enable)
    },
    enabled=!busy && !(self.device is Blocked),
    detail~,
  )
  if self.device is Blocked {
    form.button(
      "notificationSettings",
      text(NotificationSettings),
      NativePush(Settings),
    )
  } else if self.device is Failed || self.phase is PushFailed(_, _) {
    let message = match self.phase {
      PushFailed(Register, Some(404)) => text(PushUnavailable)
      PushFailed(Register, Some(409)) => text(PushLimit)
      PushFailed(_, Some(429)) => text(PushRateLimited)
      _ => text(PushFailure)
    }
    form.text(message, error=true)
    if !registered {
      form.button("retryPush", shell_text(locale, TryAgain), NativePush(Enable))
    }
  }
  if ready && registered {
    form.button(
      "test",
      text(SendTestNotification),
      NativePush(Request(Test)),
      enabled=!busy,
    )
  }
}
