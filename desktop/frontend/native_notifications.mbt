///|
#derive(Eq)
priv struct NativeNotifications {
  toasts : Array[Notification]
  checkout : @github.CheckoutNotice?
  corner : NotificationCorner
  locale : @i18n.Locale
}

///|
fn Model::native_notifications(self : Model) -> NativeNotifications? {
  let checkout = self.github.checkout.bind(checkout => {
    checkout.notice(self.locale)
  })
  if self.notifications.is_empty() && checkout is None {
    return None
  }
  Some({
    toasts: self.notifications,
    checkout,
    corner: self.display.notification_corner,
    locale: self.locale,
  })
}

///|
fn NativeNotifications::form(
  self : NativeNotifications,
) -> @mobile_shell.Form[Msg] {
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  if self.checkout is Some(notice) {
    form.items.push({
      "id": "checkout",
      "message": notice.message,
      "dismiss": notice.dismiss.map_or(Json::null(), label => {
        form.control("dismiss", label, Github(DismissCheckout))
      }),
      "toggle": notice.toggle.map_or(Json::null(), label => {
        form.control("details", label, Github(ToggleCheckoutDetails))
      }),
      "details": notice.details.map_or(Json::null(), Json::string),
    })
  }
  for toast in self.toasts {
    let id = "toast:\{toast.id}"
    form.items.push({
      "id": id,
      "message": toast.message.text(self.locale),
      "dismiss": form.control(
        id,
        shell_text(self.locale, DismissLabel),
        DismissNotification(toast.id),
      ),
    })
  }
  form
}
