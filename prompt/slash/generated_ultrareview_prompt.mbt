// Generated from ultrareview_prompt.mbt.md by moon dev_build. DO NOT EDIT.

///|
fn ultrareview_prompt() -> String {
  (
    #|Review the changes on this branch with the bundled review swarm.
    #|
    #|1. Use git to find the merge base of HEAD with the default branch.
    #|2. Call the `mbtx` tool with `filename: "@builtin/review.mbtx"` and `args: ["--swarm", "--sha", <merge base>, "--", <criteria>]`. The criteria are the Focus text below or, when it is empty, "The changes since that base are correct, well-structured and tested."
    #|3. Wait for the job with `job_wait` and read it with `job_output`; a job that failed on a blocker still has its findings there. Report the merged findings: verified ones first, then unverified ones, then the refuted list.
    #|
    #|Focus:
  )
}
