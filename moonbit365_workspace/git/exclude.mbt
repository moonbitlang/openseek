///|
/// Keep a desktop-owned directory (`.openseek`, `.worktrees`) out of
/// `git status`: append `<entry>/` to `.git/info/exclude` (repo-local,
/// unlike the user's own `.gitignore`). Only a directory `.git` qualifies —
/// a worktree or submodule keeps its real git dir elsewhere and is left
/// alone. Best-effort: a failure never blocks the caller.
pub async fn exclude_from_git(dir : @pathx.Absolute, entry : String) -> Unit {
  let git_dir = dir.join(".git")
  let is_repo = @fsx.is_dir(git_dir.to_path()) catch { _ => false }
  guard is_repo else { return }
  let exclude = git_dir.join("info").join("exclude")
  let existing = (@fsx.read_text_if_exists(exclude.to_path()) catch {
    _ => None
  }).unwrap_or("")
  for line in existing.split("\n") {
    let line = line.trim()
    if line == entry || line == "\{entry}/" {
      return
    }
  }
  let updated = if existing.is_empty() || existing.has_suffix("\n") {
    "\{existing}\{entry}/\n"
  } else {
    "\{existing}\n\{entry}/\n"
  }
  @fsx.ensure_dir(git_dir.join("info").to_path()) catch {
    _ => return
  }
  @fsx.write_text(exclude.to_path(), updated) catch {
    _ => ()
  }
}
