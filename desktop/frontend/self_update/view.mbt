///|
pub const RestartDialogId : String = "update-restart-dialog"

///|
/// Settings row controls for self-update: status text, a download's progress,
/// the restart button once a release is staged, or the accent Update button a
/// failed download restored — on the left, the Check button on the right.
pub fn State::settings_controls(
  self : State,
  dispatch : @cmd.Emit[Msg],
  locale~ : @i18n.Locale = English,
) -> Array[@html.Html] {
  let controls : Array[@html.Html] = []
  match self {
    Unknown => ()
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
    Available(version~, installable~) =>
      if installable {
        controls.push(
          @html.button(
            class="button primary",
            on_click=dispatch(ActionClicked),
            @settings.text(locale, UpdateTo(version)),
          ),
        )
      } else {
        controls.push(
          @html.span(
            class="update-status",
            @settings.text(locale, CannotInstallUpdate(version)),
          ),
        )
        controls.push(
          @html.a(
            class="button secondary setting-link",
            href=@downloads.ReleasesUrl,
            escape=true,
            target=Blank,
            rel="noopener",
            @sidebar_messages.text(locale, DownloadApps),
          ),
        )
      }
    ManualUpdate(version~, message~, ..) => {
      if message is Some(notice) {
        controls.push(@html.span(class="update-status", notice))
      }
      controls.push(
        @html.button(
          class="button primary",
          on_click=dispatch(ActionClicked),
          @settings.text(locale, DownloadUpdate(version)),
        ),
      )
    }
    Ready(version~) =>
      // The release is staged; this button is the restart the flow waits for.
      controls.push(
        @html.button(
          class="button primary",
          on_click=dispatch(ActionClicked),
          @settings.text(locale, RestartToInstall(version)),
        ),
      )
    ConfirmingRestart(version~) =>
      // The interrupt modal is up over this row; keep the button visible
      // behind it so the row does not blink while the user decides.
      controls.push(
        @html.button(
          class="button primary",
          @settings.text(locale, RestartToInstall(version)),
        ),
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
  controls.push(
    @html.button(
      class="button secondary",
      disabled=self is (Checking | Downloading(..) | Ready(..) | Restarting(..)),
      on_click=dispatch(CheckRequested),
      @settings.text(locale, CheckUpdates),
    ),
  )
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
  @rui.dialog(
    id=RestartDialogId,
    class="dialog-size-small",
    show_close=false,
    on_close=_ => dispatch(CancelRestart),
    attrs=@html.Attrs::build().aria_labelledby("update-restart-title"),
    if self is ConfirmingRestart(version~) {
      [
        @rui.dialog_header(
          @rui.dialog_title(
            id="update-restart-title",
            text(locale, RestartQuestion(version)),
          ),
        ),
        @html.div(text(locale, InterruptForUpdate)),
        @rui.dialog_footer([
          @html.button(
            class="button secondary",
            on_click=@dialog.close(RestartDialogId),
            text(locale, KeepWorking),
          ),
          @html.button(
            class="button primary",
            on_click=dispatch(ConfirmRestart),
            text(locale, RestartNow),
          ),
        ]),
      ]
    } else {
      []
    },
  )
}
