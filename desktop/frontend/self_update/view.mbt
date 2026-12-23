///|
pub const RestartDialogId : String = "update-restart-dialog"

///|
pub fn State::settings_controls(
  self : State,
  dispatch : @cmd.Emit[Msg],
  locale~ : @i18n.Locale = English,
) -> Array[@html.Html] {
  let controls : Array[@html.Html] = []
  let actions : Array[@html.Html] = []
  match self {
    Unknown | Available(installable=false, ..) => ()
    Checking =>
      controls.push(
        @html.span(
          class="update-status",
          @settings.text(locale, CheckingUpdate),
        ),
      )
    UpToDate =>
      controls.push(
        @html.span(class="update-status", @settings.text(locale, UpToDate)),
      )
    Available(version~, installable=true) =>
      actions.push(
        @rui.button(
          on_click=dispatch(ActionClicked),
          @settings.text(locale, UpdateTo(version)),
        ),
      )
    ManualUpdate(version~, message~, ..) => {
      if message is Some(notice) {
        controls.push(@html.span(class="update-status", notice))
      }
      actions.push(
        @rui.button(
          on_click=dispatch(ActionClicked),
          @settings.text(locale, DownloadUpdate(version)),
        ),
      )
    }
    Ready(version~) =>
      // The release is staged; this button is the restart the flow waits for.
      actions.push(
        @rui.button(
          on_click=dispatch(ActionClicked),
          @settings.text(locale, RestartToInstall(version)),
        ),
      )
    ConfirmingRestart(version~) =>
      // The interrupt modal is up over this row; keep the button visible
      // behind it so the row does not blink while the user decides.
      actions.push(
        @rui.button(@settings.text(locale, RestartToInstall(version))),
      )
    Downloading(version~, progress~) => {
      let (fill_class, fill_style) = match progress.percentage() {
        Some(percent) =>
          ("update-progress-fill", ["--progress-width: \{percent}%"])
        None => ("update-progress-fill indeterminate", [])
      }
      controls.push(
        @html.div(class="update-progress", [
          @html.span(
            class="update-status",
            progress.status_text(version, locale~),
          ),
          // The runtime supplies only the measured percentage. CSS owns the
          // width property and appearance; the adjacent text is the
          // accessible progress value.
          @html.div(class="update-progress-track", [
            @html.div(class=fill_class, style=fill_style, ""),
          ]),
        ]),
      )
    }
    Restarting(version~) =>
      controls.push(
        @html.span(
          class="update-status",
          @settings.text(locale, RestartingVersion(version)),
        ),
      )
    CheckFailed(message~) =>
      controls.push(@html.span(class="update-status update-error", message))
  }
  if !(self
    is (Available(installable=true, ..)
    | ManualUpdate(..)
    | Ready(..)
    | ConfirmingRestart(..))) {
    actions.push(
      @rui.button(
        variant=Secondary,
        disabled=self is (Checking | Downloading(..) | Restarting(..)),
        on_click=dispatch(CheckRequested),
        @settings.text(locale, CheckUpdates),
      ),
    )
  }
  controls.push(@html.div(class="settings-update-actions", actions))
  controls
}

///|
/// The modal shown when restarting into a staged update would cut running
/// conversations off: restarting tears the engine processes down mid-run.
/// The backdrop and the Cancel button both keep the current version running,
/// with the downloaded release parked for later.
pub fn State::confirm_restart_modal(
  self : State,
  dispatch : @cmd.Emit[Msg],
  locale~ : @i18n.Locale = English,
) -> @html.Html {
  @ui.confirmation_dialog(
    id=RestartDialogId,
    cancel_label=text(locale, KeepWorking),
    confirm_label=text(locale, RestartNow),
    destructive=false,
    on_close=_ => dispatch(CancelRestart),
    if self is ConfirmingRestart(version~) {
      Some({
        title: text(locale, RestartQuestion(version)),
        message: text(locale, InterruptForUpdate),
        cancel: Run(@dialog.close(RestartDialogId)),
        confirm: dispatch(ConfirmRestart),
      })
    } else {
      None
    },
  )
}
