// Generated from simplify_prompt.mbt.md by moon dev_build. DO NOT EDIT.

///|
fn simplify_prompt() -> String {
  (
    #|Sweep this repository for safe simplifications with the bundled simplify workflow.
    #|
    #|1. Call `mbtx` with `filename: "@builtin/simplify.mbtx"` and `ptc: true`. For `/simplify --help`, pass `["--help"]` and show the returned usage. A bare `/simplify` takes no args.
    #|   Pass a leading width (1–16) first. Preserve workflow options in order: `--scouts N`, `--max-prs N`, `--rounds N`, `--pr`, `--no-pr`, and each `--path DIR`. Keep each value in its own argument, including paths containing spaces. Put focus text after `--` and treat everything after an explicit `--` as focus.
    #|   For example, `/simplify 4 --path "core libs" --no-pr -- pattern matching` uses `["4", "--path", "core libs", "--no-pr", "--", "pattern matching"]`.
    #|2. Wait for the job with `job_wait` and read it with `job_output`. Report the base branch and commit the sweep used. If preflight fails, report why and stop. Leave the session checkout as it is.
    #|3. Report the stop reason, remaining package count, pull requests it opened, rejected changes, skipped packages and their reasons. Include worker and reviewer validation issues for each affected package, even after a successful retry or an accepted review.
    #|
    #|Focus:
  )
}
