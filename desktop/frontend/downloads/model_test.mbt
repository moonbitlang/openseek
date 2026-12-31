///|
test "a manifest lists installers in platform order and keeps its release page" {
  let body =
    // language = json
    #|{"version":"0.3.1","url":"https://example.com/r/0.3.1","platforms":{
    #|  "linux-x64":{"url":"https://example.com/linux.tar.gz"},
    #|  "freebsd-x64":{"url":"https://example.com/bsd.tar.gz"},
    #|  "browser":{"url":"https://example.com/console.tar.gz"},
    #|  "macos-arm64":{"url":"https://example.com/mac.tar.gz"},
    #|  "macos-arm64-dmg":{"url":"https://example.com/mac.dmg"},
    #|  "windows-x64":{"signature":"only"}
    #|}}
  guard @downloads.Model::update(Fetched(status=200, body~))
    is Ready(version~, page_url~, targets~) else {
    fail("expected a ready release")
  }
  assert_eq(version, "0.3.1")
  assert_eq(page_url, "https://example.com/r/0.3.1")
  assert_eq(targets.map(target => (target.os, target.label, target.url)), [
    (MacOS, "macOS · Apple Silicon", "https://example.com/mac.dmg"),
    (Linux, "Linux · x64", "https://example.com/linux.tar.gz"),
  ])
}

///|
test "a missing or malformed manifest falls back to the GitHub releases" {
  assert_true(
    @downloads.Model::update(Fetched(status=404, body="")) is Unavailable,
  )
  assert_true(
    @downloads.Model::update(Fetched(status=200, body="{}")) is Unavailable,
  )
  assert_true(@downloads.Model::update(FetchFailed) is Unavailable)
}

///|
test "the dialog reuses a loaded list and retries an unreadable one" {
  let body =
    // language = json
    #|{"version":"0.3.1","url":"https://example.com/r","platforms":{}}
  let ready = @downloads.Model::update(Fetched(status=200, body~))
  let (_, reopened) = ready.open(@cmd.none)
  assert_true(reopened == ready)
  let (_, retried) = @downloads.Model::update(FetchFailed).open(@cmd.none)
  assert_true(retried is Loading)
}

///|
test "visible_targets can exclude the Android APK entry" {
  let body =
    // language = json
    #|{"version":"0.3.1","url":"https://example.com/r/0.3.1","platforms":{
    #|  "macos-arm64-dmg":{"url":"https://example.com/mac.dmg"},
    #|  "windows-x64":{"url":"https://example.com/win.exe"},
    #|  "android":{"url":"https://example.com/app.apk"}
    #|}}
  let ready = @downloads.Model::update(Fetched(status=200, body~))
  assert_eq(ready.visible_targets().map(target => target.os), [
    MacOS,
    Windows,
    Android,
  ])
  assert_eq(
    ready.visible_targets(include_android=false).map(target => target.os),
    [MacOS, Windows],
  )
}

///|
test "open_add_device skips manifest fetch when downloads are excluded" {
  let idle = @downloads.Model()
  let (_, skipped) = idle.open_add_device(@cmd.none, include_downloads=false)
  assert_true(skipped is Idle)
  let (_, started) = idle.open_add_device(@cmd.none, include_downloads=true)
  assert_true(started is Loading)
  let failed = @downloads.Model::update(FetchFailed)
  let (_, still_failed) = failed.open_add_device(
    @cmd.none,
    include_downloads=false,
  )
  assert_true(still_failed is Unavailable)
  let (_, retried) = failed.open_add_device(@cmd.none, include_downloads=true)
  assert_true(retried is Loading)
}

///|
test "modal components preserve dialog IDs and mount lazily via ui/modal" {
  assert_eq(@downloads.DialogId, "download-dialog")
  assert_eq(@downloads.AddDeviceDialogId, "add-device-dialog")
  let _downloads_modal = @downloads.dialog_component(
    open=@rabbita.Val::constant(false),
    model=@rabbita.Val::constant(@downloads.Model()),
    locale=@rabbita.Val::constant(English),
    on_close=@cmd.none,
  )
  let _add_device_modal = @downloads.add_device_component(
    open=@rabbita.Val::constant(false),
    model=@rabbita.Val::constant(@downloads.Model()),
    locale=@rabbita.Val::constant(English),
    include_downloads=@rabbita.Val::constant(true),
    on_close=@cmd.none,
  )
}
