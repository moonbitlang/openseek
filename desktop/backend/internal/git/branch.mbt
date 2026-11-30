///|
pub async fn branch(
  payload : @protocol.GitBranchPayload,
) -> @protocol.GitBranchReply {
  let nothing : @protocol.GitBranchReply = { branch: None, diffstat: None, }
  let dir = if payload.cwd is Some(cwd) {
    @pathx.Absolute::parse_resource_path(cwd) catch {
      _ => return nothing
    }
  } else {
    guard @work_dir.session_cwd(payload.session) is Some(dir) else {
      return nothing
    }
    dir
  }
  @workspace.branch(dir.to_string(), base_hint?=payload.base_hint)
}
