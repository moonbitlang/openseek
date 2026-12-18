///|
fn remove_device_dialog(dispatch : @cmd.Emit[Msg], model : Model) -> @html.Html {
  @rui.dialog(
    id="remove-device-dialog",
    class="dialog-size-small",
    show_close=false,
    on_cancel=dispatch(Console(CancelRemoveDevice)),
    attrs=@html.Attrs::build().aria_labelledby("remove-device-title"),
    [
      @rui.dialog_header(
        @rui.dialog_title(
          id="remove-device-title",
          @settings.text(model.locale, RemoveDevice),
        ),
      ),
      @html.div(
        match model.console.device_removal {
          Confirming(name~, ..) => name
          _ => ""
        },
      ),
      @html.div(@settings.text(model.locale, RemoveDeviceWarning)),
      @rui.dialog_footer([
        @rui.button(
          variant=Outline,
          on_click=dispatch(Console(CancelRemoveDevice)),
          @settings.text(model.locale, Cancel),
        ),
        @rui.button(
          variant=Destructive,
          on_click=dispatch(Console(ConfirmRemoveDevice)),
          @settings.text(model.locale, RemoveDevice),
        ),
      ]),
    ],
  )
}

///|
fn delete_account_dialog(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> @html.Html {
  let locale = model.locale
  let (login, error, footer, on_cancel) = match
    model.account_controls.deletion {
    Idle => ("", None, [], @cmd.none)
    Confirming(login~, error~, ..) =>
      (
        login,
        error,
        [
          @rui.button(
            variant=Outline,
            on_click=dispatch(AccountDeletion(Cancel)),
            @settings.text(locale, Cancel),
          ),
          @rui.button(
            variant=Destructive,
            on_click=dispatch(AccountDeletion(Confirm)),
            @settings.text(locale, DeleteAccount),
          ),
        ],
        dispatch(AccountDeletion(Cancel)),
      )
    Deleting(login~, ..) =>
      (
        login,
        None,
        [
          @rui.button(
            variant=Outline,
            disabled=true,
            @settings.text(locale, Cancel),
          ),
          @rui.button(
            variant=Destructive,
            disabled=true,
            @settings.text(locale, DeletingAccount),
          ),
        ],
        @cmd.none,
      )
  }
  @rui.dialog(
    id="delete-account-dialog",
    class="dialog-size-small",
    show_close=false,
    on_cancel~,
    attrs=@html.Attrs::build().aria_labelledby("delete-account-title"),
    [
      @rui.dialog_header(
        @rui.dialog_title(
          id="delete-account-title",
          @settings.text(locale, DeleteAccount),
        ),
      ),
      if login.is_empty() {
        @html.nothing
      } else {
        @html.div(class="form-row-title", login)
      },
      @html.div(
        class="form-row-description",
        @settings.text(locale, DeleteAccountWarning),
      ),
      if error is Some(failure) {
        @html.div(
          class="form-row-description danger",
          attrs=@html.Attrs::build().role("alert"),
          failure.text(locale),
        )
      } else {
        @html.nothing
      },
      @rui.dialog_footer(footer),
    ],
  )
}
