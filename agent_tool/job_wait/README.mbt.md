# job_wait

`job_wait({"job_ids":["AZTjwSNFeryN7wEjRWeJqw","AZTjwSNGeryN7_7cuph2VA"]})` waits for any selected job to
finish, or for user steering. It has no timeout and does not
read logs. Read results with `job_output` after waiting. Call it alone in a tool
batch; unknown/blank ids and an empty selection are errors. Repeated ids are
deduplicated.

The tool returns a `WaitJobs` control action. The agent loop owns the async
wait, preserves input in its lossless queue, and continues the same turn.
Cancellation interrupts the turn; cancelling a losing wait branch does not
stop the job. This control is not eligible for context-ceiling salvage.

Plain-text completion with pending jobs started in the current turn prompts a
decision (`RuntimeNotice`); explicit `finish` still completes the work without
being blocked by long-lived background processes. Coordinate terminal state,
completion notice delivery, and waiter wakeup (register listeners before
checking state, and never drop the active count to zero before enqueueing the
completion notice). While waiting, `steer` interrupts the wait whereas normal
`serve` prompts stay queued. Verify with `moonx cli/just test-turn-finish`.

Use the full opaque job ID returned by `mbtx`; the Jobs panel’s short label is
for display only. “Copy job ID” copies the complete job ID.
