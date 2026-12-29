///|
pub(all) enum ConfirmationCancel {
  Run(@cmd.Cmd)
  SubmitDialog
}

///|
pub(all) struct Confirmation {
  title : String
  message : String
  cancel : ConfirmationCancel
  confirm : @cmd.Cmd
}

///|
pub fn confirmation_dialog(
  id~ : String,
  cancel_label~ : String,
  confirm_label~ : String,
  destructive~ : Bool,
  confirm_id? : String,
  confirm_disabled~ : Bool = false,
  cancel_disabled~ : Bool = false,
  on_cancel? : @cmd.Cmd,
  on_close? : @cmd.Emit[String],
  message_class? : String,
  subject~ : @html.Html = @html.nothing,
  error~ : @html.Html = @html.nothing,
  prompt : Confirmation?,
) -> @html.Html {
  let title_id = id + "-title"
  @rui.dialog(
    id~,
    class="dialog-size-small confirmation-dialog",
    show_close=false,
    on_cancel?,
    on_close?,
    attrs=@html.Attrs::build().aria_labelledby(title_id),
    if prompt is Some(prompt) {
      let (cancel_type, cancel_click) = match prompt.cancel {
        Run(cmd) => ("button", Some(cmd))
        SubmitDialog => ("submit", None)
      }
      let footer = @rui.dialog_footer([
        @rui.button(
          variant=Outline,
          type_=cancel_type,
          disabled=cancel_disabled,
          on_click?=cancel_click,
          cancel_label,
        ),
        @rui.button(
          id?=confirm_id,
          variant=if destructive { Destructive } else { Default },
          disabled=confirm_disabled,
          on_click=prompt.confirm,
          confirm_label,
        ),
      ])
      [
        @rui.dialog_header(@rui.dialog_title(id=title_id, prompt.title)),
        subject,
        @html.div(class?=message_class, prompt.message),
        error,
        if prompt.cancel is SubmitDialog {
          @html.form(method_="dialog", footer)
        } else {
          footer
        },
      ]
    } else {
      []
    },
  )
}
