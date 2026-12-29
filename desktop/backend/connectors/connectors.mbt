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
pub(all) struct GithubAuth {
  connector_id : String
  client_id : String
  token : String?
}

///|
/// Keep the GitHub credential on the importing host. An absent or expired
/// grant opens the same device login used in Settings.
pub async fn github_auth(service : Service) -> GithubAuth {
  let resource = "https://api.githubcopilot.com/mcp/"
  guard service.device_config("github", resource~)
    is Some((connector_id, device)) else {
    fail("GitHub connector unavailable")
  }
  {
    connector_id,
    client_id: device.client_id,
    token: @oauth.token(resource, DeviceCode(device)),
  }
}
