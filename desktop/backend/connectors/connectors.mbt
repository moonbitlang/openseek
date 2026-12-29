///|
pub using @shared {type Service}

///|
pub fn create(bundled : @pathx.Path?) -> Service {
  @shared.Service(
    bundled.map(path => path.to_string()),
    overrides=@skill_library.global_library_dir,
    begin_browser~,
  )
}

///|
/// Keep the GitHub credential on the importing host. An absent or expired
/// grant opens the same device login used in Settings.
pub async fn github_auth(service : Service) -> (String, String?) {
  let resource = "https://api.githubcopilot.com/mcp/"
  guard service.device_config("github", resource~) is Some(device) else {
    fail("GitHub connector unavailable")
  }
  (device.client_id, @oauth.token(resource, DeviceCode(device)))
}
