///|
/// `--no-session` combined with an explicit `--session` is a contradiction
/// every mode rejects up front, before any workspace or session work.
pub fn reject_session_contradiction(matches : @argparse.Matches) -> Unit raise {
  if matches
    is {
      flags: { "no-session": true, .. },
      values: { "session": [session, ..], .. },
      ..
    } &&
    !session.is_blank() {
    fail("--no-session contradicts --session; pick one behavior")
  }
}

///|
/// Reject contradictory or explicitly empty artifact CLI options up front,
/// before creating any workspace, scratch directory, or session state.
pub fn reject_artifacts_contradiction(
  matches : @argparse.Matches,
) -> Unit raise {
  let no_artifacts = matches.flags.get("no-artifacts") is Some(true)
  let raw = match matches.values.get("artifacts-dir") {
    Some([dir, ..]) => dir.trim().to_owned()
    _ => ""
  }
  let explicit = matches.sources.get("artifacts-dir") is Some(Argv)
  if explicit && raw.is_empty() {
    fail("--artifacts-dir must not be empty")
  }
  if no_artifacts && (!raw.is_empty() || explicit) {
    fail("--no-artifacts contradicts --artifacts-dir; pick one behavior")
  }
}
