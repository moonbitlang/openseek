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
      let fill = match progress.percentage() {
        Some(percent) =>
          @ui.progress_fill(
            class="update-progress-fill",
            percent_tenths=percent * 10,
          )
        None => @ui.progress_fill(class="update-progress-fill indeterminate")
      }
      controls.push(
        @html.div(class="update-progress", [
          @html.span(
            class="update-status",
            progress.status_text(version, locale~),
          ),
          @ui.progress_track(class="update-progress-track", [fill]),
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
pub fn confirm_restart_modal(
  state~ : @rabbita.Val[State],
  locale~ : @rabbita.Val[@i18n.Locale],
  dispatch~ : @cmd.Emit[Msg],
  on_open_sub? : (@cmd.Cmd) -> @sub.Sub,
) -> @rabbita.Val[@html.Html] {
  @modal.view(
    id=RestartDialogId,
    target=state.map(state => {
      match state {
        ConfirmingRestart(version~) => Some(version)
        _ => None
      }
    }),
    on_close=dispatch(CancelRestart),
    on_open_sub?,
    class="dialog-size-small confirmation-dialog",
    children=(modal, version_val) => {
      version_val.view2(locale, (version, locale) => {
        @html.fragment([
          @modal.header(
            @modal.title(modal~, text(locale, RestartQuestion(version))),
          ),
          @html.div(text(locale, InterruptForUpdate)),
          @modal.footer([
            @rui.button(
              variant=Outline,
              on_click=modal.close(),
              text(locale, KeepWorking),
            ),
            @rui.button(
              variant=Default,
              on_click=dispatch(ConfirmRestart),
              text(locale, RestartNow),
            ),
          ]),
        ])
      })
    },
  )
}
