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
/// Cancel only the attempt for which the host has durably ruled out
/// publication. Return the name of any checkout retained for manual
/// recovery. Detach it from the session so retries never adopt those files.
pub async fn Registry::cancel_preparation(
  registry : Registry,
  workspace : @pathx.Absolute,
  session : String,
  attempt : String,
) -> String? {
  worktree_registry_lock.acquire()
  defer worktree_registry_lock.release()
  let shared = registry.lock_worktrees_file(workspace)
  defer shared.release()
  let entries = registry.read_worktrees_unlocked(workspace, strict=true)
  guard entries.iter().find_first(e => e.sessions.contains(session))
    is Some(entry) &&
    entry.checkout is Detached(reference) &&
    reference == "\{WorktreeRecoveryPrefix}\{entry.name}-\{attempt}" else {
    return None
  }
  guard entry.sessions == [session] else {
    raise WorktreeError("pending worktree ownership has changed")
  }
  let reason = "\{entry.lock_prefix()}\{attempt}"
  let retained = try {
    remove_preparation(workspace, entry, reference, reason)
    None
  } catch {
    _ => {
      if worktree_lock_reason(workspace, entry.name) == Some(reason) {
        finish_worktree_creation(workspace, entry)
      }
      Some(entry.name)
    }
  }
  registry.write_worktrees(workspace, entries.filter(e => e.name != entry.name))
  retained
}

///|
async fn remove_preparation(
  workspace : @pathx.Absolute,
  entry : WorktreeEntry,
  reference : String,
  reason : String,
) -> Unit {
  let target = worktree_dir(workspace, entry.name)
  let state = checkout_states(workspace).get(entry.name)
  let exists = @fsx.exists(target.to_path())
  if state is Some(state) {
    let own_lock = state.lock_reason == Some(reason)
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
}
