///|
fn Model::web_remove_device_target(self : Model) -> String? {
  if @mobile_shell.owns(DeviceDialogs) {
    return None
  }
  match self.console.device_removal {
    Confirming(name~, ..) => Some(name)
    _ => None
  }
}

///|
fn remove_device_dialog_modal(
  state : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  @modal.view(
    id="remove-device-dialog",
    target=state.map(Model::web_remove_device_target),
    on_close=emit(Console(CancelRemoveDevice)),
    on_open_sub=close => {
      @dismiss.on_back("remove-device-dialog-back", level=TopLayer, _ => close)
    },
    class="dialog-size-small confirmation-dialog",
    children=(modal, name_val) => {
      name_val.view2(locale, (name, locale) => {
        let title = @settings.text(locale, RemoveDevice)
        @html.fragment([
          @modal.header(@modal.title(modal~, title)),
          @html.div(name),
          @html.div(@settings.text(locale, RemoveDeviceWarning)),
          @modal.footer([
            @rui.button(
              variant=Outline,
              on_click=modal.close(),
              @settings.text(locale, Cancel),
            ),
            @rui.button(
              variant=Destructive,
              on_click=emit(Console(ConfirmRemoveDevice)),
              title,
            ),
          ]),
        ])
      })
    },
  )
}

///|
#derive(Eq)
priv struct DeleteAccountDialogInput {
  login : String
  error : AccountDeleteError?
  deleting : Bool
}

///|
fn Model::web_delete_account_input(self : Model) -> DeleteAccountDialogInput? {
  guard self.web_delete_account_open() else { return None }
  match self.account_controls.deletion {
    Idle => None
    Confirming(login~, error~, ..) => Some({ login, error, deleting: false, })
    Deleting(login~, ..) => Some({ login, error: None, deleting: true, })
  }
}

///|
fn delete_account_dialog_modal(
  state : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let target = state.map(Model::web_delete_account_input)
  let dismissible = target.map(opt => {
    match opt {
      Some(input) => !input.deleting
      None => true
    }
  })
  @modal.view(
    id="delete-account-dialog",
    target~,
    on_close=emit(AccountDeletion(Cancel)),
    close_on_escape=dismissible,
    close_on_backdrop=dismissible,
    on_open_sub=close => {
      @dismiss.on_back("delete-account-dialog-back", level=TopLayer, _ => close)
    },
    class="dialog-size-small confirmation-dialog",
    children=(modal, input_val) => {
      input_val.view2(locale, (input, locale) => {
        @html.fragment([
          @modal.header(
            @modal.title(modal~, @settings.text(locale, DeleteAccount)),
          ),
          if !input.login.is_empty() {
            @html.div(class="form-row-title", input.login)
          } else {
            @html.nothing
          },
          @html.div(
            class="form-row-description",
            @settings.text(locale, DeleteAccountWarning),
          ),
          if input.error is Some(failure) {
            @ui.inline_error(failure.text(locale), announce=Alert)
          } else {
            @html.nothing
          },
          @modal.footer([
            @rui.button(
              variant=Outline,
              disabled=input.deleting,
              on_click=modal.close(),
              @settings.text(locale, Cancel),
            ),
            @rui.button(
              variant=Destructive,
              disabled=input.deleting,
              on_click=emit(AccountDeletion(Confirm)),
              @settings.text(
                locale,
                if input.deleting {
                  DeletingAccount
                } else {
                  DeleteAccount
                },
              ),
            ),
          ]),
        ])
      })
    },
  )
}
