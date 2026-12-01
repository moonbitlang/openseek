///|
pub async fn branch(cwd : String, base_hint? : String) -> GitBranchReply {
  let nothing : GitBranchReply = { branch: None, diffstat: None, }
  let base = workspace_path(cwd) catch { _ => return nothing }
  guard head_branch(base) is Some(branch) else {
    // Not a repository, or no git: there is nothing to count either.
    return nothing
  }
  let diffstat = git_diffstat(base, hint?=base_hint)
  // The count takes long enough — a diff, plus one subprocess per untracked
  // file — for an agent to check out something else while it runs. The two
  // fields are applied together by the client, so a name from before the move
  // paired with totals from after it would read as one coherent answer while
  // being neither. Report the branch as it stands now, and let the next probe
  // supply totals to match it.
  //
  // What this cannot catch is a checkout that leaves and returns inside the
  // same count: the name matches at both ends while some files were read on
  // the other branch. Catching it needs a repository-mutation marker, and Git
  // offers none that is always there — the reflog can be switched off — so the
  // detection would be as unreliable as the race is rare, and the only remedy
  // it enables is measuring again, possibly without end. The totals are a
  // display figure that every run boundary and every popover opening
  // recomputes; a two-checkout round trip inside one count corrects itself at
  // the next one.
  guard head_branch(base) is Some(after) else {
    return { branch: None, diffstat: None, }
  }
  if after != branch {
    return { branch: Some(after), diffstat: None, }
  }
  { branch: Some(branch), diffstat, }
}

///|
/// The branch checked out at `dir` (`git rev-parse --abbrev-ref HEAD`), with
/// a detached HEAD named by its short hash instead of the literal "HEAD".
/// None when `dir` is not a git repository or git is unavailable.
async fn head_branch(dir : @path.Path) -> String? {
  let name = match git_probe(dir, ["rev-parse", "--abbrev-ref", "HEAD"]) {
    Some("HEAD") => git_probe(dir, ["rev-parse", "--short", "HEAD"])
    Some(name) if !name.is_empty() => Some(name)
    // An unborn HEAD has no commit for `rev-parse` to resolve — it fails
    // outright — but the symbolic branch is already there. That is the state a
    // fresh `git init` leaves, where every line is staged or untracked and so
    // is exactly what the diffstat's empty-tree baseline exists to count.
    _ => git_probe(dir, ["symbolic-ref", "--short", "HEAD"])
  }
  guard name is Some(name) && !name.is_empty() else { return None }
  Some(name)
}

///|
/// The branch `HEAD` points at, and nothing else. Unlike `branch` this
/// does not stand in a short hash for a detached checkout: a hash is a fine
/// thing to show a person and a nonsense thing to hand an API that filters by
/// branch name.
async fn symbolic_branch(dir : @path.Path) -> String? {
  guard git_probe(dir, ["symbolic-ref", "--short", "--quiet", "HEAD"])
    is Some(output) else {
    return None
  }
  let name = single_line(output)
  if name.is_empty() {
    None
  } else {
    Some(name)
  }
}

///|
/// Whether some remote already has `branch`. Read from the remote-tracking
/// refs, so it answers for the state this checkout last saw — which is exactly
/// the state a push from here updates.
async fn branch_on_remote(dir : @path.Path, branch : String) -> Bool {
  for remote in git_remotes(dir) {
    if git_probe(dir, [
        "rev-parse",
        "--verify",
        "--quiet",
        "refs/remotes/\{remote}/\{branch}",
      ])
      is Some(_) {
      return true
    }
  }
  false
}

///|
/// The configured remotes, in Git's order.
async fn git_remotes(dir : @path.Path) -> Array[String] {
  let remotes : Array[String] = []
  guard git_probe(dir, ["remote"]) is Some(listing) else { return remotes }
  for line in listing.split("\n") {
    let remote = line.trim_end(chars="\r")
    if !remote.is_empty() {
      remotes.push(remote.to_owned())
    }
  }
  remotes
}

///|
/// Git's empty tree. A repository whose `HEAD` has no commit yet still has an
/// index worth diffing, and every Git version spells this baseline object the
/// same way, so it is a constant rather than something to ask the repository
/// for.
const EmptyTreeObject : String = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"

///|
/// How many untracked files the diffstat counts before it settles for
/// `partial`. Each one costs a `git diff` of its own, and a workspace holding
/// hundreds of them has an unignored build directory rather than that much
/// work in progress.
const MaxUntrackedDiffFiles : Int32 = 100

///|
/// How large an untracked file may be and still be counted. `git diff
/// --no-index` reads the whole file to count its lines — measured at roughly
/// twice the file's size resident — and this runs thirty-two at a time, at
/// every run boundary and every time the popover opens. An unignored dataset
/// or log would turn a decorative chip into gigabytes of repeated reading, so
/// anything this large is left out of the count and marked `partial` instead.
/// The reader's own one-megabyte ceiling is the precedent.
const MaxUntrackedDiffBytes : Int64 = 1048576L

///|
/// How long either half of the diffstat may take. This is a number beside a
/// branch name, refreshed at every run boundary and every time the popover
/// opens, so it answers in about the time a glance takes or it does not
/// answer: a repository slow enough to reach this will be slow again on the
/// next probe, and reporting nothing beats holding a bridge request open.
/// Generous against what the work actually costs — a modified 128 MiB tracked
/// text file measured 1.5s — so only the genuinely pathological trips it.
const DiffstatTimeoutMs : Int32 = 5000

///|
/// This branch's whole delta, counted locally: from where it left its base
/// straight to the working tree, so a commit and an unsaved edit weigh the
/// same and the number keeps moving as the agent works. Which base is
/// `git_branch_base`'s problem — `hint` carries what the branch's pull request
/// says, when the client has heard from one.
async fn git_diffstat(dir : @path.Path, hint? : String) -> GitDiffStat? {
  // An unborn HEAD has no commit to diff against, but its index can already
  // hold staged additions, so the empty tree stands in for the missing commit.
  guard git_probe(dir, ["rev-parse", "--verify", "--quiet", "HEAD"]) is Some(_) else {
    return git_diffstat_from(dir, EmptyTreeObject, None)
  }
  let (baseline, base) = git_branch_base(dir, hint?)
  git_diffstat_from(dir, baseline, base)
}

///|
/// The remote-tracking ref to measure from. A hinted branch is looked for on
/// `origin`, the repository a pull request's base belongs to for every
/// checkout that is not a fork; a hint `origin` does not have falls through to
/// the default rather than measuring from nothing.
async fn git_base_ref(dir : @path.Path, hint? : String) -> String? {
  if hint is Some(branch) && !branch.is_empty() {
    let hinted = "origin/\{branch}"
    if git_probe(dir, ["rev-parse", "--verify", "--quiet", hinted]) is Some(_) {
      return Some(hinted)
    }
  }
  guard git_probe(dir, [
      "rev-parse", "--abbrev-ref", "--verify", "--quiet", "origin/HEAD",
    ])
    is Some(output) else {
    return None
  }
  let name = single_line(output)
  // A dangling `origin/HEAD` abbreviates to itself and names no branch.
  if name.is_empty() || name == "origin/HEAD" {
    None
  } else {
    Some(name)
  }
}

///|
/// Whether `branch` is the repository's own default branch. The symbolic
/// remote-tracking ref is Git's local statement of that identity; comparing
/// names, rather than commits, keeps a feature branch made at the current
/// default-branch tip eligible for its own pull request.
async fn is_default_branch(dir : @path.Path, branch~ : String) -> Bool {
  git_base_ref(dir) is Some(base) && base == "origin/\{branch}"
}

///|
/// Where this branch's work starts, and the ref that decided it.
///
/// `hint` is the branch the caller already knows this one merges into, taken
/// from its pull request. That is the only exact answer there is: a branch
/// records nothing about where it came from, and a base that is itself a
/// feature branch — a stacked pull request — is not something a local rule
/// could produce, since a local rule can only ever consider default branches.
///
/// Without a hint the answer is `origin/HEAD`, the remote's own statement of
/// its default branch. Being one guess rather than a search it is wrong in the
/// same place every time: a fork checkout with no pull request yet measures
/// against the fork's default, which may sit far behind the upstream the
/// branch was really cut from. Opening the pull request corrects it.
///
/// Falling back to `HEAD` — no origin, no default branch, unrelated histories
/// — leaves the count covering uncommitted work alone, which the absent ref
/// name tells the composer to say out loud instead of implying a comparison
/// never made.
async fn git_branch_base(dir : @path.Path, hint? : String) -> (String, String?) {
  guard git_base_ref(dir, hint?) is Some(base_ref) else {
    return ("HEAD", None)
  }
  guard git_probe(dir, ["merge-base", "HEAD", base_ref]) is Some(output) else {
    return ("HEAD", None)
  }
  let commit = single_line(output)
  if commit.is_empty() {
    ("HEAD", None)
  } else {
    (commit, Some(base_ref))
  }
}

///|
/// Sum everything between `baseline` and the working tree: one `git diff
/// --numstat` for what Git tracks, plus the untracked files counted one at a
/// time. None when Git could not answer at all — the branch chip stands on its
/// own.
async fn git_diffstat_from(
  dir : @path.Path,
  baseline : String,
  base : String?,
) -> GitDiffStat? {
  // `-- .` scopes the diff to the conversation workspace, which may be a
  // subdirectory of the repository, exactly as `git.changes` does. With no
  // second revision the comparison runs to the working tree, so uncommitted
  // edits land in the same total as the commits before them.
  //
  // Nothing bounds what this reads: the per-file caps below cover untracked
  // files, while a tracked one is inside the diff Git computes in one go. A
  // modified 128 MiB tracked text file measured 1.5s locally, so a repository
  // that keeps generated artifacts under version control can run far longer
  // than a glance — hence the deadline rather than a size rule, which would
  // silently score a large file that Git would have counted fine as zero.
  guard @async.with_timeout_opt(DiffstatTimeoutMs, () => {
      git_probe(dir, ["diff", "--numstat", baseline, "--", "."])
    })
    is Some(Some(tracked)) else {
    // Git failed, or it is still going. Either way nothing is counted, so
    // there is no floor to report and the chip stands on the branch alone.
    return None
  }
  let tracked = { ..parse_numstat(tracked), base, }
  // Exact output, not `probe`: trimming would eat a leading space of the
  // first NUL-separated path.
  let listing = git_output(dir, [
    "ls-files", "--others", "--exclude-standard", "-z", "--", ".",
  ]) catch {
    // The listing itself was unreadable — a filename that is not valid UTF-8
    // defeats the text conversion even though Git succeeded. Every untracked
    // file is then missing from the total, which is a floor, not the whole.
    _ => return Some({ ..tracked, partial: true, })
  }
  // `--others` spells its paths from Git's current directory, which is this
  // workspace. Validating each one lexically keeps a path that cannot address
  // a file under the workspace from reaching the command line at all.
  let paths : Array[@path.Path] = []
  let mut partial = false
  for path in listing.split("\u{0}") {
    // The listing is NUL-terminated, so its last field is empty by
    // construction — that is the record separator, not a file left out.
    guard !path.is_empty() else { continue }
    guard git_tree_relative(path.to_owned()) is Some(relative) else {
      partial = true
      continue
    }
    if paths.length() >= MaxUntrackedDiffFiles {
      partial = true
      break
    }
    paths.push(relative)
  }
  // Bounded per file, but a hundred of them on a slow filesystem is still a
  // wait nobody asked for. The tracked side is already counted here, so a
  // deadline reached leaves a floor rather than nothing.
  guard @async.with_timeout_opt(DiffstatTimeoutMs, () => {
      @async.all(
        [
          for path in paths => {
            () => {
              guard untracked_is_countable(dir, path) else { return None }
              git_untracked_numstat(dir, path)
            }
          }
        ],
        max_concurrency=32,
      )
    })
    is Some(counts) else {
    return Some({ ..tracked, partial: true, })
  }
  let mut added = tracked.added
  let mut files = tracked.files
  for count in counts {
    if count is Some(count) {
      added += count.added
      files += count.files
    } else {
      // A file that could not be counted leaves the total a floor, and the
      // chip says so rather than presenting it as the whole.
      partial = true
    }
  }
  Some({ added, removed: tracked.removed, files, base, partial, })
}

///|
/// Whether counting this untracked file is worth handing to Git, decided
/// before any subprocess exists.
///
/// Two things are refused. Anything that is not a regular file: a named pipe
/// in the workspace would leave `git diff --no-index` waiting on a writer that
/// may never come, and the probe has no business blocking on one. And anything
/// past `MaxUntrackedDiffBytes`, since Git reads the whole file to count its
/// lines. The kind is checked first because opening a pipe to size it would
/// block just as surely.
///
/// A refusal is reported as a failure, which the caller already turns into a
/// `partial` total — the file did not vanish, it simply was not counted.
async fn untracked_is_countable(dir : @path.Path, path : @path.Path) -> Bool {
  let native = dir.join(path).to_string()
  let kind = @fs.kind(native, follow_symlink=false) catch { _ => return false }
  guard kind is Regular else { return false }
  let file = @fs.open(native, mode=ReadOnly) catch { _ => return false }
  defer file.close()
  let size = file.size() catch { _ => return false }
  size <= MaxUntrackedDiffBytes
}

///|
/// One untracked file's line count, which `git diff --numstat` cannot report:
/// numstat only sees what Git tracks, and `git add --intent-to-add` would
/// write to the user's index to answer a display question. Diffing against
/// `/dev/null` — a magic path name in Git's no-index mode on every platform,
/// not a device file — buys Git's own counting, binary detection included.
/// `--no-index` reports "there are differences" as exit status 1, the way
/// `diff` does, so only a higher status is a failure.
async fn git_untracked_numstat(
  dir : @path.Path,
  path : @path.Path,
) -> GitDiffStat? {
  let (code, stdout) = git_output_with_status(dir, [
    "diff",
    "--numstat",
    "--no-index",
    "--",
    "/dev/null",
    path.0,
  ]) catch {
    _ => return None
  }
  let stat = parse_numstat(stdout)
  // Status 1 is `--no-index`'s "there were differences", but it is also what a
  // path Git could not read exits with — a file the agent deleted between
  // `ls-files` and this command, which is an ordinary race in a live
  // workspace. The two are told apart by the output: a real difference always
  // produces a record, so status 1 with none is the failure.
  guard !(code == 1 && stat.files == 0) else { return None }
  Some(stat)
}

///|
/// Sum `git diff --numstat` output. Only the two leading counts are read: the
/// path field is quoted, escaped, and respelled for renames, and nothing here
/// needs it. A binary file reports `-` for both counts, contributing a changed
/// file with no lines rather than a parse failure. The caller supplies the
/// baseline this was measured from; the numbers alone do not know it.
fn parse_numstat(output : String) -> GitDiffStat {
  let mut added = 0
  let mut removed = 0
  let mut files = 0
  for line in output.split("\n") {
    let line = line.trim_end(chars="\r")
    guard line.split_once("\t") is Some((added_text, rest)) else { continue }
    guard rest.split_once("\t") is Some((removed_text, _)) else { continue }
    files += 1
    added += @string.parse_int(added_text) catch { _ => 0 }
    removed += @string.parse_int(removed_text) catch { _ => 0 }
  }
  { added, removed, files, base: None, partial: false, }
}

///|
/// Git's textual plumbing commands terminate their single-line output with a
/// line ending. Remove only that terminator: leading or trailing spaces can be
/// significant in repository paths.
fn single_line(output : String) -> String {
  output.trim_end(chars="\r\n").to_owned()
}

///|
/// Validate an untrusted Git tree path lexically. Unlike ordinary file reads,
/// this must not follow the current working-tree symlink: `HEAD:path` reads a
/// repository object and is safe even when that symlink now points outside.
fn git_tree_relative(path : String) -> @path.Path? {
  let relative = @path.Path(path)
  guard !relative.is_absolute() else { return None }
  let relative = relative.normalize()
  guard relative.0 != ".." && !relative.0.has_prefix("..\{@path.sep}") else {
    return None
  }
  Some(relative)
}

///|
/// Resolve one revision to an immutable commit identity. A missing revision is
/// ordinary (an unborn HEAD or an object that disappeared), so any failure to
/// resolve reads as None.
async fn revision_commit(dir : @path.Path, revision : String) -> String? {
  guard git_probe(dir, ["rev-parse", "--verify", "\{revision}^{commit}"])
    is Some(commit) &&
    !commit.is_empty() else {
    return None
  }
  Some(commit)
}

///|
fn valid_commit_identity(revision : String) -> Bool {
  if revision.length() != 40 && revision.length() != 64 {
    return false
  }
  for character in revision {
    let code = character.to_int()
    let digit = code >= '0'.to_int() && code <= '9'.to_int()
    let lower = code >= 'a'.to_int() && code <= 'f'.to_int()
    let upper = code >= 'A'.to_int() && code <= 'F'.to_int()
    if !(digit || lower || upper) {
      return false
    }
  }
  true
}
