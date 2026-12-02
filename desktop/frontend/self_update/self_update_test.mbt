///|
/// Run one self-update transition twice to verify purity and idempotence.
fn step(
  state : @self_update.State,
  msg : @self_update.Msg,
  locale~ : @i18n.Locale = English,
  any_conversation_busy~ : Bool = false,
) -> (@self_update.State, @self_update.Effect?) raise {
  let emit : @cmd.Emit[@self_update.Msg] = Emit(_ => @cmd.none)
  let (_, once, effect_once) = state.update(
    emit,
    msg,
    locale~,
    any_conversation_busy~,
  )
  let (_, twice, effect_twice) = state.update(
    emit,
    msg,
    locale~,
    any_conversation_busy~,
  )
  assert_eq(once, twice)
  assert_eq(effect_once, effect_twice)
  (once, effect_once)
}

///|
fn start_download(version~ : String) -> @self_update.State raise {
  let (downloading, effect) = step(
    @self_update.State(),
    CheckFinished(
      result=Available(version~, installable=true, unavailable_reason=None),
      explicit=false,
    ),
  )
  assert_eq(effect, None)
  downloading
}

///|
fn stage_release(version~ : String) -> @self_update.State raise {
  let downloading = start_download(version~)
  let (ready, effect) = step(downloading, Downloaded(version~))
  assert_eq(effect, None)
  ready
}

///|
fn start_restart(version~ : String) -> @self_update.State raise {
  let ready = stage_release(version~)
  let (restarting, effect) = step(ready, ActionClicked)
  assert_eq(effect, None)
  restarting
}

///|
test "a check finding an installable release downloads it by itself" {
  let found : @protocol.CheckUpdateReply = Available(
    version="0.2.0",
    installable=true,
    unavailable_reason=None,
  )
  // The quiet startup check and the user asking from Settings download the
  // same way; only the restart waits for a click.
  for explicit in [false, true] {
    let (next, effect) = step(
      @self_update.State(),
      CheckFinished(result=found, explicit~),
    )
    assert_eq(effect, None)
    assert_eq(next.sidebar_label(), Some("Downloading…"))
    assert_false(next.sidebar_enabled())
    debug_inspect(
      next,
      content=(
        #|Downloading(
        #|  version="0.2.0",
        #|  progress={ downloaded_bytes: 0, total_bytes: None },
        #|)
      ),
    )
  }
}

///|
test "an unavailable startup update reports why without offering Update" {
  let (result, effect) = step(
    @self_update.State(),
    CheckFinished(
      result=Available(
        version="0.2.0",
        installable=false,
        unavailable_reason=Some("Move MoonBit365.app to Applications."),
      ),
      explicit=false,
    ),
  )
  assert_eq(effect, Some(NotifyError("Move MoonBit365.app to Applications.")))
  assert_eq(result.sidebar_label(), None)
  assert_false(result.sidebar_enabled())
  debug_inspect(
    result,
    content="Available(version=\"0.2.0\", installable=false)",
  )
}

///|
test "a package-less release stays informational" {
  let (result, effect) = step(
    @self_update.State(),
    CheckFinished(
      result=Available(
        version="0.2.0",
        installable=false,
        unavailable_reason=None,
      ),
      explicit=false,
    ),
  )
  assert_eq(effect, None)
  assert_eq(result.sidebar_label(), None)
  assert_false(result.sidebar_enabled())
  debug_inspect(
    result,
    content="Available(version=\"0.2.0\", installable=false)",
  )
}

///|
test "quiet startup outcomes leave no trace; explicit ones answer" {
  let initial = @self_update.State()
  for
    result in (
      [UpToDate, Unreachable(reason="offline"), Malformed(reason="not json")] :
      Array[@protocol.CheckUpdateReply]) {
    let (silent, effect) = step(initial, CheckFinished(result~, explicit=false))
    assert_eq(silent, initial)
    assert_eq(effect, None)
  }
  let (ok, ok_effect) = step(
    initial,
    CheckFinished(result=UpToDate, explicit=true),
  )
  assert_eq(ok_effect, None)
  debug_inspect(ok, content="UpToDate")
  let (offline, offline_effect) = step(
    initial,
    CheckFinished(result=Unreachable(reason="offline"), explicit=true),
  )
  assert_eq(offline_effect, None)
  debug_inspect(
    offline,
    content="CheckFailed(message=\"Could not reach the update server: offline\")",
  )
  let (malformed, malformed_effect) = step(
    initial,
    CheckFinished(result=Malformed(reason="not json"), explicit=true),
  )
  assert_eq(malformed_effect, None)
  debug_inspect(
    malformed,
    content="CheckFailed(message=\"The update server answered unusably: not json\")",
  )
}

///|
test "a broken package entry is loud even when the app asked" {
  let (state, effect) = step(
    @self_update.State(),
    CheckFinished(
      result=Broken(version="0.2.0", reason="url is not https"),
      explicit=false,
    ),
  )
  assert_eq(
    effect,
    Some(
      NotifyError(
        "MoonBit 365 0.2.0 is published but its package is unusable: url is not https",
      ),
    ),
  )
  debug_inspect(
    state,
    content="CheckFailed(message=\"MoonBit 365 0.2.0 is published but its package is unusable: url is not https\")",
  )
  // Explicit checks surface the message inline in Settings without a duplicate toast.
  let (explicit_state, explicit_effect) = step(
    @self_update.State(),
    CheckFinished(
      result=Broken(version="0.2.0", reason="url is not https"),
      explicit=true,
    ),
  )
  assert_eq(explicit_state, state)
  assert_eq(explicit_effect, None)
}

///|
test "manual update stores the download link and surfaces migration notices" {
  let dmg_url = "https://moonbit365.com/desktop/releases/v0.3.0/MoonBit365.dmg"
  let (with_notice, notice_effect) = step(
    @self_update.State(),
    CheckFinished(
      result=ManualUpdate(
        version="0.3.0",
        download_url=dmg_url,
        message=Some("Download the new installer."),
      ),
      explicit=false,
    ),
  )
  assert_eq(notice_effect, Some(NotifyError("Download the new installer.")))
  assert_eq(with_notice.sidebar_label(), Some("Update"))
  assert_true(with_notice.sidebar_enabled())
  let (clicked, click_effect) = step(with_notice, ActionClicked)
  assert_eq(clicked, with_notice)
  assert_eq(click_effect, Some(OpenExternalLink(dmg_url)))
  // A plain manual download (for example Windows) stays quiet on startup.
  let (quiet, quiet_effect) = step(
    @self_update.State(),
    CheckFinished(
      result=ManualUpdate(
        version="0.3.0",
        download_url="https://moonbit365.com/desktop/releases/v0.3.0/MoonBit365-windows-x64-setup.exe",
        message=None,
      ),
      explicit=false,
    ),
  )
  assert_eq(quiet_effect, None)
  debug_inspect(
    quiet,
    content=(
      #|ManualUpdate(
      #|  version="0.3.0",
      #|  download_url="https://moonbit365.com/desktop/releases/v0.3.0/MoonBit365-windows-x64-setup.exe",
      #|  message=None,
      #|)
    ),
  )
  // A late background failure cannot clear an already-resolved manual offer.
  let (preserved, preserved_effect) = step(
    quiet,
    CheckFinished(result=Unreachable(reason="timed out"), explicit=false),
  )
  assert_eq(preserved, quiet)
  assert_eq(preserved_effect, None)
}

///|
test "a finished download stages the release; restarting stays a click away" {
  let downloading = start_download(version="0.2.0")
  let (progressed, progress_effect) = step(
    downloading,
    DownloadProgress(downloaded_bytes=42, total_bytes=Some(100)),
  )
  assert_eq(progress_effect, None)
  assert_eq(progressed.sidebar_label(), Some("Downloading 42%"))
  debug_inspect(
    progressed,
    content=(
      #|Downloading(
      #|  version="0.2.0",
      #|  progress={ downloaded_bytes: 42, total_bytes: Some(100) },
      #|)
    ),
  )
  // Downloaded stages the release instead of swapping it: restarting is the
  // user's call.
  let (staged, staged_effect) = step(progressed, Downloaded(version="0.2.0"))
  assert_eq(staged_effect, None)
  assert_eq(staged.sidebar_label(), Some("Restart to update"))
  assert_true(staged.sidebar_enabled())
  debug_inspect(staged, content="Ready(version=\"0.2.0\")")
  // With nothing running, the restart click applies immediately.
  let (clicked, click_effect) = step(staged, ActionClicked)
  assert_eq(click_effect, None)
  assert_eq(clicked.sidebar_label(), Some("Restarting…"))
  assert_false(clicked.sidebar_enabled())
  debug_inspect(clicked, content="Restarting(version=\"0.2.0\")")
  // On macOS, a CloseWindow reply asks the root shell to close the window.
  let (closing, close_effect) = step(clicked, RestartReply(CloseWindow))
  assert_eq(closing, clicked)
  assert_eq(close_effect, Some(CloseWindow))
}

///|
test "the staged version comes from the host, not the stale check" {
  let downloading = start_download(version="0.2.0")
  // The host's download-time re-check staged a release newer than the one
  // this flow started from; the notification's version wins.
  let (staged, effect) = step(downloading, Downloaded(version="0.2.1"))
  assert_eq(effect, None)
  debug_inspect(staged, content="Ready(version=\"0.2.1\")")
}

///|
test "clicking the restored offer retries the download" {
  let (available, _) = step(
    start_download(version="0.2.0"),
    Failed(message="network reset"),
  )
  assert_eq(available.sidebar_label(), Some("Update"))
  assert_true(available.sidebar_enabled())
  // A retry starts the download again; it is harmless while conversations
  // run, so it does not ask first.
  let (clicked, effect) = step(
    available,
    ActionClicked,
    any_conversation_busy=true,
  )
  assert_eq(effect, None)
  debug_inspect(
    clicked,
    content=(
      #|Downloading(
      #|  version="0.2.0",
      #|  progress={ downloaded_bytes: 0, total_bytes: None },
      #|)
    ),
  )
}

///|
test "a staged release survives stale check replies and re-check clicks" {
  let staged = stage_release(version="0.2.0")
  let (after_reply, reply_effect) = step(
    staged,
    CheckFinished(result=UpToDate, explicit=false),
  )
  assert_eq(after_reply, staged)
  assert_eq(reply_effect, None)
  let (after_click, click_effect) = step(staged, CheckRequested)
  assert_eq(after_click, staged)
  assert_eq(click_effect, None)
}

///|
test "restarting asks first while a conversation runs" {
  let staged = stage_release(version="0.2.0")
  let (asked, asked_effect) = step(
    staged,
    ActionClicked,
    any_conversation_busy=true,
  )
  assert_eq(asked_effect, None)
  assert_true(asked.confirming_restart())
  assert_false(asked.sidebar_enabled())
  debug_inspect(asked, content="ConfirmingRestart(version=\"0.2.0\")")
  // Cancel parks the staged release; confirm applies it.
  let (kept, kept_effect) = step(asked, CancelRestart)
  assert_eq(kept_effect, None)
  assert_false(kept.confirming_restart())
  assert_eq(kept, staged)
  let (confirmed, confirmed_effect) = step(asked, ConfirmRestart)
  assert_eq(confirmed_effect, None)
  assert_false(confirmed.confirming_restart())
  debug_inspect(confirmed, content="Restarting(version=\"0.2.0\")")
}

///|
test "a failed download says why and restores the offer" {
  let (progressed, _) = step(
    start_download(version="0.2.0"),
    DownloadProgress(downloaded_bytes=42, total_bytes=Some(100)),
  )
  let (failed, effect) = step(progressed, Failed(message="digest mismatch"))
  assert_eq(effect, Some(NotifyError("digest mismatch")))
  debug_inspect(
    failed,
    content="Available(version=\"0.2.0\", installable=true)",
  )
}

///|
test "a failed apply says why and withdraws the offer" {
  let restarting = start_restart(version="0.2.0")
  let (failed, effect) = step(
    restarting,
    Failed(message="the app location became read-only"),
  )
  assert_eq(effect, Some(NotifyError("the app location became read-only")))
  assert_eq(failed.sidebar_label(), None)
  assert_false(failed.sidebar_enabled())
  debug_inspect(
    failed,
    content="Available(version=\"0.2.0\", installable=false)",
  )
}

///|
test "a stale check reply cannot clobber a download in flight" {
  let (downloading, _) = step(
    start_download(version="0.2.0"),
    DownloadProgress(downloaded_bytes=42, total_bytes=Some(100)),
  )
  let (next, effect) = step(
    downloading,
    CheckFinished(result=UpToDate, explicit=false),
  )
  assert_eq(next, downloading)
  assert_eq(effect, None)
}

///|
test "late update progress cannot revive an available release" {
  let (available, _) = step(
    start_download(version="0.2.0"),
    Failed(message="interrupted"),
  )
  let (next, effect) = step(
    available,
    DownloadProgress(downloaded_bytes=42, total_bytes=Some(100)),
  )
  assert_eq(next, available)
  assert_eq(effect, None)
}

///|
test "Windows keeps a prepared restart retryable when Proton owns the quit" {
  let starting = start_restart(version="0.2.0")
  for
    reply in (
      [RestartRequested, RetryRestart(reason="busy")] :
      Array[@protocol.ApplyUpdateReply]) {
    let (after, effect) = step(starting, RestartReply(reply))
    debug_inspect(after, content="Ready(version=\"0.2.0\")")
    assert_eq(
      effect,
      if reply is RetryRestart(reason~) {
        Some(NotifyError(reason))
      } else {
        None
      },
    )
    let (stale, stale_effect) = step(after, RestartReply(reply))
    assert_eq(stale, after)
    assert_eq(stale_effect, None)
  }
  let (reopened, reopened_effect) = step(
    @self_update.State(),
    CheckFinished(result=InstallInterrupted(version="0.2.0"), explicit=false),
  )
  debug_inspect(
    reopened,
    content="Available(version=\"0.2.0\", installable=true)",
  )
  assert_true(reopened_effect is Some(NotifyError(_)))
}
