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
  to_desktop_git_branch_reply(
    @workspace.branch(dir.to_string(), base_hint?=payload.base_hint),
  )
}

///|
fn to_desktop_git_diff_stat(
  value : @workspace.GitDiffStat,
) -> @protocol.GitDiffStat {
  {
    added: value.added,
    removed: value.removed,
    files: value.files,
    base: value.base,
    partial: value.partial,
  }
}

///|
fn to_desktop_git_branch_reply(
  value : @workspace.GitBranchReply,
) -> @protocol.GitBranchReply {
  {
    branch: value.branch,
    diffstat: value.diffstat.map(to_desktop_git_diff_stat),
  }
}
