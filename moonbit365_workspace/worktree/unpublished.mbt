///|
/// No user is present to confirm discarding files during recovery. Include
/// ignored files and inspect initialized submodules whose ignored files are
/// invisible to the parent repository's status.
async fn require_clean_checkout(dir : @pathx.Absolute) -> Unit {
  let status = @gitx.run(dir, [
    "status", "--porcelain", "--ignored", "--untracked-files=all", "--ignore-submodules=none",
  ])
  guard status.is_empty() else {
    raise WorktreeError("refusing to discard files in \{dir}")
  }
  for path in gitlink_paths(@gitx.output(dir, ["ls-tree", "-r", "-z", "HEAD"])) {
    let child = dir.join(path)
    guard @fsx.exists(child.to_path()) else { continue }
    if @fsx.exists(child.join(".git").to_path()) {
      require_clean_checkout(child)
    } else if !@fs.readdir(child.to_string(), include_hidden=true).is_empty() {
      raise WorktreeError("refusing to discard files in \{child}")
    }
  }
}

///|
/// Undo a failed create(unpublished=true). The host must verify the session
/// is still unpublished and exclude publication through the end of this call.
/// Keep the registration until both Git operations have finished so an
/// interrupted rollback can itself be retried.
pub async fn Registry::discard_unpublished(
  registry : Registry,
  workspace : @pathx.Absolute,
  session : String,
) -> Unit {
  worktree_registry_lock.acquire()
  defer worktree_registry_lock.release()
  let shared = registry.lock_worktrees_file(workspace)
  defer shared.release()
  let entries = registry.read_worktrees_unlocked(workspace)
  guard entries.iter().find_first(e => e.sessions.contains(session))
    is Some(entry) else {
    return
  }
  guard entry.sessions == [session] && entry.checkout is Detached(reference) else {
    raise WorktreeError("pending worktree ownership has changed")
  }
  let target = worktree_dir(workspace, entry.name)
  let state = checkout_states(workspace).get(entry.name)
  let exists = @fsx.exists(target.to_path())
  if state is Some(state) {
    let salt = reference.exact_view(start=reference.length() - 32)
    let own_lock = state.lock_reason == Some("\{entry.lock_prefix()}\{salt}")
    guard own_lock || (!entry.provisioning && state.lock_reason is None) else {
      raise WorktreeError("pending worktree lock has changed")
    }
    if exists {
      guard @gitx.is_linked_worktree(target) &&
        @gitx.run(target, ["rev-parse", "HEAD"]) == entry.base &&
        @gitx.output_with_status(target, ["symbolic-ref", "-q", "HEAD"]).0 == 1 else {
        raise WorktreeError("pending worktree checkout has changed")
      }
      require_clean_checkout(target)
    }
    let args = ["worktree", "remove", "--force"]
    if own_lock {
      args.push("--force")
    }
    args.push("\{WorktreesDirName}/\{entry.name}")
    ignore(@gitx.run(workspace, args))
  } else if exists {
    raise WorktreeError("unrecognized checkout at \{target}")
  }
  if !@gitx.run(workspace, ["for-each-ref", "--format=%(refname)", reference]).is_empty() {
    ignore(
      @gitx.run(workspace, [
        "update-ref",
        "--no-deref",
        "-d",
        reference,
        entry.base,
      ]),
    )
  }
  registry.write_worktrees(workspace, entries.filter(e => e.name != entry.name))
}
