// Domain-specific normalization that cannot be represented by sharing the
// typed protocol payload directly with the engine.

///|
fn @protocol.SettingsSetPayload::to_patch(
  self : @protocol.SettingsSetPayload,
) -> @engine.SettingsPatch {
  { provider: self.provider, providers: self.providers, }
}

///|
fn @protocol.SessionPayload::canonical_session(
  self : @protocol.SessionPayload,
) -> String {
  self.session.trim().to_owned()
}

///|
fn @protocol.ArchivedSessionPayload::canonical_session(
  self : @protocol.ArchivedSessionPayload,
) -> String {
  self.session.trim().to_owned()
}

///|
test "session move payload has one canonical id" {
  let payload : @protocol.SessionPayload = @json.from_json({
    "session": "  s-canonical  ",
  })
  assert_eq(payload.canonical_session(), "s-canonical")
}
