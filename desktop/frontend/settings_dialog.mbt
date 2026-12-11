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
