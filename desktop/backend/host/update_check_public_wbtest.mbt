///|
test "available update replies carry an optional unavailability reason" {
  assert_true(
    ToJson::to_json(
      @protocol.Available(
        version="0.2.0",
        installable=false,
        unavailable_reason=Some("move the app to Applications"),
      ),
    )
    is {
      "kind": String("available"),
      "version": String("0.2.0"),
      "installable": False,
      "unavailable_reason": String("move the app to Applications"),
      ..
    },
  )
  assert_true(
    ToJson::to_json(
      @protocol.Available(
        version="0.2.0",
        installable=true,
        unavailable_reason=None,
      ),
    )
    is {
      "kind": String("available"),
      "installable": True,
      "unavailable_reason": Null,
      ..
    },
  )
}

///|
test "manual update replies round-trip over JSON" {
  let reply : @protocol.CheckUpdateReply = ManualUpdate(
    version="0.3.0",
    download_url="https://moonbit365.com/desktop/releases/v0.3.0/MoonBit365.dmg",
    message=Some("Download the new installer."),
  )
  let decoded : @protocol.CheckUpdateReply = @json.from_json(
    ToJson::to_json(reply),
  )
  assert_true(decoded == reply)
}
