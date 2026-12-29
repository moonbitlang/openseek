# `run` requests and results (v1)

`openseek run --input-format json --result-file PATH` reads one request from
stdin and publishes one final result at `PATH`. The options are independent:
a command-line task can also use `--result-file`. Stdout is the human-readable
answer, not the JSON result; stderr carries progress and diagnostics. For live
progress, follow the session log rather than parsing either stream.

The authoritative schemas and decoders are [RunRequest](../../protocol/run_request.mbt)
and [RunResult](../../protocol/run_result.mbt). See the [CLI examples](../../tests/cram/run-requests.md)
for executable requests and the [golden fixtures](../../protocol/run_result_test.mbt)
for exact result encodings.

## Requests

JSON input replaces the positional task. A general request supplies `input.task`;
a preset takes its own input and produces a typed report. If both `--kind` and
the request specify a kind, they must agree. An unknown kind never falls back
to the general agent. A supplied `request_id` is echoed for correlation.

Choose the stdin framing to match the parent's lifetime:

- **Batch:** send one JSON document and close stdin. The child reads through
  EOF; closing the pipe completes input, not the run.
- **Managed (`--cancel-on-stdin-eof`):** send one newline-terminated request
  and keep stdin open. Closing it during the run requests cancellation and
  produces an `interrupted` result. EOF before the request produces `failed`.
  Other processes holding copies of the write end can delay EOF.

Managed runs are delegated work. They start new sessions, cannot escalate
permissions or delegate again, and reject duplicate options so a caller cannot
replace values pinned by the launcher. Only one managed general run can hold
the workspace lock at a time. A preset also requires a new session.

## Result file lifecycle

Give each attempt a **fresh, exclusive path**. Relative paths resolve from the
process working directory, not `--dir`.

1. Normally `run` removes a pre-existing result when it starts. Argument errors
   can stop the process **before** that cleanup, leaving a stale success in
   place. Concurrent runs sharing a path can overwrite each other's results.
   With `--result-root`, the target must instead be a new file inside that
   root; an existing target is refused, never removed or replaced.
2. On a controlled ending, including failure before the turn starts, `run`
   writes a uniquely named temporary sibling and renames it onto `PATH`.
   Readers see no file or a complete result. The rename is atomic, not a disk
   sync guarantee against power loss. Publication failure causes nonzero exit.
3. Drain stdout and stderr while the child runs and wait for exit. A final
   diagnostic may follow publication. Read the result for this attempt only.

**A missing result file means the run did not finish.** It is not a written
`failed` result and never proves success. An invocation error, crash, signal
such as `SIGTERM`, or publication failure can leave no file. Use managed EOF
rather than killing the child when cancellation needs a recorded outcome.

## Result and exit status

The file contains one UTF-8 JSON object on one line, followed by a newline.
This is the failure fixture from `protocol/run_result_test.mbt`:

```json
{"version":1,"status":"failed","reason":"an API key is required"}
```

`--result-file` does not change exit semantics. Only `completed` exits zero;
all other statuses exit nonzero. Use JSON `status` to distinguish the outcomes,
not stdout, the human-readable `reason`, or a session terminal event. Treat a
zero exit without a result as an error.

Completion means the task produced its output, not that the findings were
favorable. A completed review can report blockers. Conversely, a preset can
finish its turn without submitting a report (`no_report`), and an output error
after the turn can still make the run `failed`.

`usage` sums known reports from this turn's main model requests, including
failed attempts. It excludes child runs; do not add it to live counters.
`steps` counts completed responses, not attempts. `usage_coverage` gives
`attempts` and `reported`: for example, a failed attempt reporting 110 tokens
and a successful retry with no report yield 110 known tokens and coverage
1 of 2. If the retry explicitly reports zero, coverage is 2 of 2. When no
attempt reports usage, `usage` is absent. Older files without coverage do
not establish completeness. None of these fields determines provider billing.

## Compatibility

Readers ignore unknown optional fields. Requests explicitly reject `schema`:
the engine cannot enforce a caller-defined report schema. Adding optional
fields does not require a version bump; changing an existing field or adding
a result status does.

`parse_run_result` rejects an unsupported version (`UnsupportedVersion`) or
unknown status (`Malformed`). Report these as protocol errors, not task
failures. Never infer success from an unfamiliar result.
