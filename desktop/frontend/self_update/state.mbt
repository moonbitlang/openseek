// The self-update flow, driven from the frontend: the app asks `check_update`
// once at startup (and whenever the user asks in Settings) and starts
// `download_update` by itself as soon as a check reports an installable
// release. The staged download then waits in `Ready` until the user asks to
// restart — confirming first when a conversation would be interrupted — and
// only that click walks `apply_update` → window close. The update manifest
// lives on the SeekMoon origin; there is one release stream, so the requests
// carry no parameters.

///|
/// Byte progress for the package currently being downloaded. The total is
/// optional because HTTP permits responses without Content-Length.
#derive(Debug, Eq)
priv struct DownloadProgress {
  downloaded_bytes : Int64
  total_bytes : Int64?
}

///|
fn DownloadProgress::percentage(self : DownloadProgress) -> Int32? {
  match self.total_bytes {
    Some(total) if total > 0 =>
      Some(
        @cmp.minimum(
          100,
          (self.downloaded_bytes.to_double() * 100.0 / total.to_double()).to_int(),
        ),
      )
    _ => None
  }
}

///|
fn DownloadProgress::status_text(
  self : DownloadProgress,
  version : String,
  locale~ : @i18n.Locale = English,
) -> String {
  match (self.percentage(), self.total_bytes) {
    (Some(percent), Some(total)) => {
      let downloaded_mb = self.downloaded_bytes / (1024 * 1024)
      let total_mb = @cmp.maximum(1L, total / (1024 * 1024))
      @settings.text(
        locale,
        DownloadProgress(version, percent, downloaded_mb, total_mb),
      )
    }
    _ if self.downloaded_bytes > 0 =>
      @settings.text(
        locale,
        DownloadBytes(version, self.downloaded_bytes / (1024 * 1024)),
      )
    _ => @settings.text(locale, DownloadVersion(version))
  }
}

///|
fn DownloadProgress::sidebar_label(
  self : DownloadProgress,
  locale~ : @i18n.Locale = English,
) -> String {
  match self.percentage() {
    Some(percent) => text(locale, DownloadingPercent(percent))
    None => text(locale, Downloading)
  }
}

///|
test "update download progress labels known and unknown totals" {
  let known : DownloadProgress = {
    downloaded_bytes: 50 * 1024 * 1024,
    total_bytes: Some(100 * 1024 * 1024),
  }
  assert_eq(known.percentage(), Some(50))
  assert_eq(known.sidebar_label(), "Downloading 50%")
  assert_eq(
    known.status_text("0.2.0"),
    "Downloading 0.2.0… 50% (50 / 100 MB)",
  )
  let unknown : DownloadProgress = {
    downloaded_bytes: 3 * 1024 * 1024,
    total_bytes: None,
  }
  assert_eq(unknown.percentage(), None)
  assert_eq(unknown.sidebar_label(), "Downloading…")
  assert_eq(unknown.status_text("0.2.0"), "Downloading 0.2.0… 3 MB")
}

///|
/// Where the self-update flow stands. Who asked (the user from Settings or
/// the app at startup) travels with the request instead — `explicit` on
/// `CheckFinished` — since it is a property of the reply's routing, not of
/// the state.
#derive(Debug, Eq)
enum State {
  Unknown
  Checking
  UpToDate
  // A newer release; `installable` gates whether a download can start — a
  // dev binary or a platform without a package only gets the announcement.
  // Installable releases download themselves straight from the check, so
  // this state is the resting point after a failed download, where the
  // accent button offers a retry.
  Available(version~ : String, installable~ : Bool)
  // A newer release that must be downloaded manually (below
  // `min_autoupdate_version` or a platform without in-place self-update).
  ManualUpdate(version~ : String, download_url~ : String, message~ : String?)
  // A download in flight — started by the app itself right after a check,
  // or by a retry click on the restored offer.
  Downloading(version~ : String, progress~ : DownloadProgress)
  // Downloaded and staged; restarting is the user's call.
  Ready(version~ : String)
  // The modal asking to interrupt running conversations is up.
  ConfirmingRestart(version~ : String)
  // The bundle is swapped; the window is about to close.
  Restarting(version~ : String)
  // What the Settings row shows when a check could not answer.
  CheckFailed(message~ : String)
}

///|
pub fn State::State() -> State {
  Unknown
}

///|
pub(all) enum Msg {
  CheckRequested
  CheckFinished(result~ : @protocol.CheckUpdateReply, explicit~ : Bool)
  ActionClicked
  ConfirmRestart
  CancelRestart
  DownloadProgress(downloaded_bytes~ : Int64, total_bytes~ : Int64?)
  Downloaded(version~ : String)
  Failed(message~ : String)
  RestartReply(@protocol.ApplyUpdateReply)
}

///|
/// Root-shell side effects requested by a self-update transition.
#derive(Debug, Eq)
pub(all) enum Effect {
  NotifyError(String)
  OpenExternalLink(String)
  CloseWindow
}

///|
/// Whether the restart confirmation modal is open over the window.
pub fn State::confirming_restart(self : State) -> Bool {
  self is ConfirmingRestart(..)
}

///|
/// The Account menu tracks the automatic download and offers a restart once
/// the release is staged.
pub fn State::sidebar_label(
  self : State,
  locale~ : @i18n.Locale = English,
) -> String? {
  match self {
    Available(installable=true, ..) | ManualUpdate(..) =>
      Some(text(locale, UpdateLabel))
    Downloading(progress~, ..) => Some(progress.sidebar_label(locale~))
    Ready(..) | ConfirmingRestart(..) =>
      Some(text(locale, RestartToUpdateLabel))
    Restarting(..) => Some(text(locale, RestartingLabel))
    _ => None
  }
}

///|
pub fn State::sidebar_enabled(self : State) -> Bool {
  self is (Available(installable=true, ..) | ManualUpdate(..) | Ready(..))
}

///|
/// Pure state transition for the self-update subsystem. Host RPC commands are
/// returned via `Cmd`; root-shell side effects (error toast, external link,
/// window close) are returned via `Effect?`.
pub fn State::update(
  self : State,
  dispatch : @cmd.Emit[Msg],
  msg : Msg,
  locale~ : @i18n.Locale = English,
  any_conversation_busy~ : Bool = false,
) -> (@cmd.Cmd, State, Effect?) {
  match msg {
    CheckRequested =>
      // A user-initiated check; never stacks on an in-flight one, never
      // interrupts a download already underway, and never clobbers a staged
      // download waiting for its restart.
      if self
        is (Checking
        | ConfirmingRestart(..)
        | Downloading(..)
        | Ready(..)
        | Restarting(..)) {
        (@cmd.none, self, None)
      } else {
        (check_for_updates(dispatch, explicit=true), Checking, None)
      }
    CheckFinished(result~, explicit~) => {
      // A stale reply must not clobber a flow the user has since started
      // (confirming, downloading); only the waiting states accept results.
      guard self is (Unknown | Checking | UpToDate | CheckFailed(..)) else {
        return (@cmd.none, self, None)
      }
      match result {
        Available(version~, installable=true, ..) =>
          // An installable release downloads itself — restarting into it
          // stays the user's call.
          (
            download_update(dispatch),
            Downloading(version~, progress={
              downloaded_bytes: 0,
              total_bytes: None,
            }),
            None,
          )
        Available(version~, installable=false, unavailable_reason~) =>
          (
            @cmd.none,
            Available(version~, installable=false),
            unavailable_reason.map(reason => NotifyError(reason)),
          )
        ManualUpdate(version~, download_url~, message~) => {
          let effect : Effect? = if !explicit && message is Some(notice) {
            Some(NotifyError(notice))
          } else {
            None
          }
          (@cmd.none, ManualUpdate(version~, download_url~, message~), effect)
        }
        UpToDate =>
          // Only worth stating when the user asked; a quiet startup check
          // leaves nothing behind.
          (@cmd.none, if explicit { UpToDate } else { Unknown }, None)
        Unreachable(reason~) =>
          // Offline is routine for the app, an answer for the user.
          if explicit {
            (
              @cmd.none,
              CheckFailed(message=text(locale, UpdateServer(reason))),
              None,
            )
          } else {
            (@cmd.none, Unknown, None)
          }
        Malformed(reason~) =>
          // A garbage manifest also happens under captive portals, so the
          // app asking stays quiet (the host logged it); the user asking
          // gets the truth.
          if explicit {
            (
              @cmd.none,
              CheckFailed(message=text(locale, UpdateReply(reason))),
              None,
            )
          } else {
            (@cmd.none, Unknown, None)
          }
        InstallInterrupted(version~) =>
          (
            @cmd.none,
            Available(version~, installable=true),
            Some(
              NotifyError(@settings.text(locale, InstallInterrupted(version))),
            ),
          )
        Broken(version~, reason~) => {
          // A broken package entry can only be the publisher's fault:
          // loud both ways.
          let message = "MoonBit 365 \{version} is published but its package is unusable: \{reason}"
          let effect : Effect? = if explicit {
            None
          } else {
            Some(NotifyError(message))
          }
          (@cmd.none, CheckFailed(message~), effect)
        }
      }
    }
    ActionClicked =>
      // The one accent button walks the whole flow: from an offer it retries
      // the download (harmless while conversations run), from a staged
      // download it restarts — asking first when that would cut a
      // conversation off. The button does not render in other states, but a
      // stale click must not restart a download or replay an apply.
      match self {
        Available(version~, installable=true) =>
          (
            download_update(dispatch),
            Downloading(version~, progress={
              downloaded_bytes: 0,
              total_bytes: None,
            }),
            None,
          )
        ManualUpdate(download_url~, ..) =>
          (@cmd.none, self, Some(OpenExternalLink(download_url)))
        Ready(version~) =>
          if any_conversation_busy {
            (@cmd.none, ConfirmingRestart(version~), None)
          } else {
            (apply_update(dispatch), Restarting(version~), None)
          }
        _ => (@cmd.none, self, None)
      }
    ConfirmRestart =>
      if self is ConfirmingRestart(version~) {
        (apply_update(dispatch), Restarting(version~), None)
      } else {
        (@cmd.none, self, None)
      }
    CancelRestart =>
      if self is ConfirmingRestart(version~) {
        // The download already happened; declining the restart just parks
        // the staged release until the user is ready.
        (@cmd.none, Ready(version~), None)
      } else {
        (@cmd.none, self, None)
      }
    DownloadProgress(downloaded_bytes~, total_bytes~) =>
      if self is Downloading(version~, ..) {
        (
          @cmd.none,
          Downloading(version~, progress={ downloaded_bytes, total_bytes, }),
          None,
        )
      } else {
        // A late event must not revive a completed, failed, or never-started
        // download after the UI has moved to another state.
        (@cmd.none, self, None)
      }
    Downloaded(version~) =>
      if self is Downloading(..) {
        // Staged, not applied: swapping the bundle under the running app
        // waits for the user's restart, so nothing is pulled out from
        // beneath the process (or the person) mid-flight. The version shown
        // from here on is the one the host actually staged — its deliberate
        // re-check may have picked up a release newer than the one this
        // flow started from.
        (@cmd.none, Ready(version~), None)
      } else {
        (@cmd.none, self, None)
      }
    Failed(message~) => {
      // A failed download can be retried. A failed swap means the preflight
      // no longer considers this location replaceable, so withdraw the
      // button until a fresh check says otherwise. Both failures say why.
      let next = match self {
        Downloading(version~, ..) => Available(version~, installable=true)
        Restarting(version~) => Available(version~, installable=false)
        other => other
      }
      (@cmd.none, next, Some(NotifyError(message)))
    }
    RestartReply(reply) =>
      if self is Restarting(version~) {
        match reply {
          CloseWindow => (@cmd.none, self, Some(CloseWindow))
          RestartRequested => (@cmd.none, Ready(version~), None)
          RetryRestart(reason~) =>
            (@cmd.none, Ready(version~), Some(NotifyError(reason)))
        }
      } else {
        (@cmd.none, self, None)
      }
  }
}

///|
test "staged version comes from host and explicit failures record localized messages" {
  let emit : @cmd.Emit[Msg] = Emit(_ => @cmd.none)
  let (_, downloading, _) = State().update(
    emit,
    CheckFinished(
      result=Available(
        version="0.2.0",
        installable=true,
        unavailable_reason=None,
      ),
      explicit=false,
    ),
  )
  // The host's download-time re-check staged a release newer than the one
  // this flow started from; the notification's version wins.
  let (_, staged, _) = downloading.update(emit, Downloaded(version="0.2.1"))
  assert_true(staged is Ready(version="0.2.1"))
  let (_, offline, _) = State().update(
    emit,
    CheckFinished(result=Unreachable(reason="offline"), explicit=true),
  )
  assert_true(offline is CheckFailed(message~) && message.contains("offline"))
  let (_, malformed, _) = State().update(
    emit,
    CheckFinished(result=Malformed(reason="not json"), explicit=true),
  )
  assert_true(
    malformed is CheckFailed(message~) && message.contains("not json"),
  )
}

///|
pub extend State with Debug::{to_repr}

///|
pub extend State with Eq::{equal, not_equal}

///|
pub extend Effect with Debug::{to_repr}

///|
pub extend Effect with Eq::{equal, not_equal}
