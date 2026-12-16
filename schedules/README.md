# Scheduling decisions

Desktop calls this package directly. Other hosts can run `openseek schedules apply`
with a single JSON request on standard input, closed at EOF. The command emits
one decision on standard output. It performs no agent, filesystem or network work.

Each request supplies `version: 1`, `op`, `now` in Unix milliseconds and one
owner's `state`. The initial state is `{"entries":[],"runs":[]}`. The host
serializes decisions for that owner. Only the host supplies the state, clock,
identifiers and execution outcomes. Schedule IDs must be unique within
`entries`, and run IDs must be unique within `runs`.

| Operation | Additional input | Effect |
| --- | --- | --- |
| `save` | `payload` with `spec`, `run_now` and optional `id`. Supply a fresh top-level `new_id` when creating a plan. | Create or edit a plan. |
| `action` | `payload` with `id` and `action` (`pause`, `resume`, `run`, `stop` or `delete`). | Update a plan or request cancellation. |
| `tick` | Optional `unavailable_schedule_ids` array of plan IDs. | Advance deadlines and select starts. Unavailable workspaces skip the occurrence and leave capacity for other plans. |
| `finish` | `run_id`, terminal `status` and optional original `turn_failed` event as `failure`. | Settle one execution. An HTTP 402 with code `insufficient_credits` pauses its plan on failure. |
| `recover` | None | Mark unresolved runs interrupted and skip missed deadlines. |

For example, this creates a recurring plan with a pending immediate run.

```json
{
  "version": 1,
  "op": "save",
  "now": 1000,
  "new_id": "daily",
  "state": {"entries": [], "runs": []},
  "payload": {
    "run_now": true,
    "spec": {
      "name": "Daily check",
      "task": "Review the latest changes",
      "workspace": "project",
      "timing": {"kind": "every", "minutes": 1440},
      "timeout_minutes": 30
    }
  }
}
```

A `spec` may omit `workspace` and `model`. The host validates workspace
ownership and resolves the identifier. A one-time plan uses
`{"kind":"once","at":1700000000000}`. Timeouts range from 1 to 1440 minutes.

Each entry has a `state` describing automatic scheduling.

| State | Meaning |
| --- | --- |
| `{"kind":"active","next_at":61000}` | The next automatic deadline, in Unix milliseconds. For a one-time plan this must equal its configured time. |
| `{"kind":"paused","reason":"manual"}` | A user paused the plan. |
| `{"kind":"paused","reason":"insufficient_credits"}` | A failed run exhausted the available credits. |
| `{"kind":"completed"}` | A one-time deadline was consumed or missed. Run outcomes are recorded separately. |

Editing keeps a pending manual request, the previous skip reason and any pause.
If timing is unchanged, even a deadline already due stays pending until the next
tick. Changing the timing of an active or completed plan sets a new deadline.
A paused plan needs an explicit `resume` even after a timing change. Resume
uses the updated interval or future one-time deadline. A manual `run` or
`run_now` queues a single execution without resuming automatic scheduling.

Supply `unavailable_schedule_ids` on each tick for plans whose workspaces the
host cannot reserve. A skipped attempt records `workspace_unavailable`. The
host still verifies ownership before dispatch.

For a failed execution, `finish` accepts the original `turn_failed` event
with its required `error` string and optional provider details. An HTTP status
must be an integer from 100 through 599. Omit `failure` when no such event
exists. A malformed event fails the command before the run is settled.

When `change.status` is `refused`, keep the previous state and report
`change.reason`. A malformed request fails the command. Otherwise commit
`change.state` with the following reservations before dispatching any work.

- For each item in `start`, find its `schedule_id` and reserve a new session
  and a unique run. Append the run to `runs` with `id`, `schedule_id`, `name`,
  `workspace`, `session`, `started_at` and `status: {"kind":"running"}`.
  A local file log can supply `log_path`. Use the returned `approval`,
  `max_steps` and `timeout_minutes` for this execution.
- Each `stop` item is an active run ID. Cancel only the corresponding execution.
  Report the terminal status through `finish` when it actually ends.

Tick after queuing work, when a deadline arrives and when capacity becomes
available. A queued manual run waits for capacity. Periodic runs skip busy
slots, including when a manual request for the same plan is waiting. On restart,
first settle known durable outcomes with `finish`, then call `recover` before
ticking. Recovery clears queued manual requests. Never resubmit an interrupted
run.
