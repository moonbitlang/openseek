///|
fn remove_device_dialog(dispatch : @cmd.Emit[Msg], model : Model) -> @html.Html {
  let cancel = dispatch(Console(CancelRemoveDevice))
  let title = @settings.text(model.locale, RemoveDevice)
  @ui.confirmation_dialog(
    id="remove-device-dialog",
    cancel_label=@settings.text(model.locale, Cancel),
    confirm_label=title,
    destructive=true,
    on_cancel=cancel,
    subject=@html.div(
      match model.console.device_removal {
        Confirming(name~, ..) => name
        _ => ""
      },
    ),
    Some({
      title,
      message: @settings.text(model.locale, RemoveDeviceWarning),
      cancel: Run(cancel),
      confirm: dispatch(Console(ConfirmRemoveDevice)),
    }),
  )
}

///|
fn delete_account_dialog(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> @html.Html {
  let locale = model.locale
  let (login, error, deleting, cancel) = match model.account_controls.deletion {
    Idle => (None, None, false, @cmd.none)
    Confirming(login~, error~, ..) =>
      (Some(login), error, false, dispatch(AccountDeletion(Cancel)))
    Deleting(login~, ..) => (Some(login), None, true, @cmd.none)
  }
  @ui.confirmation_dialog(
    id="delete-account-dialog",
    cancel_label=@settings.text(locale, Cancel),
    confirm_label=@settings.text(
      locale,
      if deleting { DeletingAccount } else { DeleteAccount },
    ),
    destructive=true,
    cancel_disabled=deleting,
    confirm_disabled=deleting,
    on_cancel=cancel,
    message_class="form-row-description",
    subject=if login is Some(name) && !name.is_empty() {
      @html.div(class="form-row-title", name)
    } else {
      @html.nothing
    },
    error=if error is Some(failure) {
      @html.div(
        class="form-row-description danger",
        attrs=@html.Attrs::build().role("alert"),
        failure.text(locale),
      )
    } else {
      @html.nothing
    },
    if login is None {
      None
    } else {
      Some({
        title: @settings.text(locale, DeleteAccount),
        message: @settings.text(locale, DeleteAccountWarning),
        cancel: Run(cancel),
        confirm: dispatch(AccountDeletion(Confirm)),
      })
    },
  )
}
