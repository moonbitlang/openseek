# Local scheduled tasks

Date: 2026-09-13. Implemented scope: a lightweight Desktop host timer that
launches independent `openseek run` processes. This replaces the earlier
proposal for scheduled continuation of existing conversations.

## Behavior

- Create or edit a named task with an automatically created working directory (default)
  or an attached project, with a one-time delay
  or a fixed interval in minutes. An optional model overrides the host default.
- The primary host runs the timer for its application lifetime. Closing or
  refreshing a client page does not stop it. Exiting the host stops scheduling.
- Different plans can run concurrently, up to four CLI processes. The same
  plan cannot overlap itself. Periodic occurrences at capacity are skipped;
  explicit Run now requests wait for capacity.
- Missed times are not replayed. Startup advances expired intervals to their
  next future time and completes expired one-time plans. A tick more than a
  minute late is skipped, covering sleep/wake gaps.
- Save and run now atomically saves the plan and queues an extra immediate run.
  Editing preserves pending manual requests, skip reasons and unchanged deadlines.
  A paused plan stays paused even after a timing change. A completed one-time
  plan can be scheduled again by setting a new future time or interval.
- A plan that cannot start (no automatic folder can be named, for example)
  is skipped with a reason; other due plans still launch on that tick.
- Run now preserves the plan's automatic state and future deadline. Pause stops
  future and queued launches. Stop run cancels the current process. A running
  plan must be stopped before it can be deleted. History is retained.
- Automatic folders live at `~/OpenSeek/Scheduled/<plan-id>`.
  The host creates and indexes the plain folder before the first CLI launch,
  without Git/worktree requirements; later
  runs reuse it and retain progress files. Deleting a plan retains its folder.
- Each run gets its own session. It runs in the selected project directory;
  independent sessions do not isolate changes to the same files.
- The host applies the existing provider/credential/toolchain configuration.
  CLI arguments are passed as an argument array, with the task after `--`.
  Credentials are passed through the existing environment builder, not stored
  in plans. Unattended runs use `--approval=never`, refusing escalation.
- Every run has a user-visible timeout (1–1440 minutes) and a 1000-step limit.
  Startup diagnostics also go into the log. Stdout/stderr redirect to a durable log file, so output cannot fill a pipe
  or accumulate unbounded host memory.
- A zero exit code is checked against the session's durable terminal: setup
  failures and max-step exhaustion must not appear as successful work.
- The Scheduled page shows lightweight running status and stop controls.
  Open session reuses the existing transcript viewer during and after a run.
  The host follower tails durable CLI events; an operation lease prevents a
  second writer or archive from racing the CLI. The composer is read-only
  while a scheduled run is active; host status refresh restores it on completion.
  View log also works for failures before a session was created. Large logs
  use the existing file-read size limit and remain available at their path.
- CLI sessions become visible once their durable record exists.
  Completion publishes a session-change notification to refresh clients.

## Architecture

```mermaid
flowchart LR
  UI[Scheduled page] --> API[Typed Desktop endpoints]
  API --> Host[Host schedules service]
  Host --> Store[Schedule configuration and history]
  Host --> CLI[Independent openseek run processes]
  CLI --> Session[Existing session store]
  CLI --> Log[Run log files]
  Session --> Viewer[Existing session viewer]
```

The host service in `desktop/backend/engine/schedules.mbt` owns persistence,
workspace resolution and process management. It imports the MoonBit365
[scheduling module](../../schedules/README.md) directly. OpenSeek runs each
selected task through the ordinary `run` command.
The scheduling module distinguishes active, paused and completed plans. Hosts supplying
a structured HTTP 402 `insufficient_credits` failure can pause the affected
plan until the user resumes it.
The primary host starts it from `ApiState::start_services` in
`desktop/backend/api/services.mbt`; `desktop/backend/api` exposes
`schedules.list`, `schedules.save`, and `schedules.action`. Explicit protocol
codecs reject malformed configuration and unknown timing, status, action,
skip and refusal variants. A save or action replies `Changed` with the new
state or `Refused` with a `ScheduleRefusal` the user can correct (another
host owns the store, the schedule is gone, the project is detached, the time
has passed, the schedule is running or queued); failures to read or save the
store stay errors. An entry records why its last occurrence did not launch as
a `ScheduleSkip`, and the frontend renders refusals and skips in the page
language.

State lives in `<host-runtime>/schedules/schedules.json`. Only the owner
rewrites a version 1 file as version 2 on first load. A disabled one-time plan
whose deadline has passed becomes completed. Other disabled plans become
manually paused because version 1 did not record a reason. Older hosts
cannot read version 2. Desktop protocol revision 28 carries the new states.
A mutex serializes modifications. A temporary file is synced and renamed
before publishing the new in-memory state. Corrupt or unreadable state is an
error, never an empty plan list. Running records are persisted before process
launch and settled after process exit. Startup marks leftover Running records
Interrupted without retrying them; there is no exactly-once or automatic
recovery promise. A failed result save retries the save, not the task.

Directory registration broadcasts before the CLI follower starts, so clients
can place its commits. Opening a scheduled session also reconciles its directory
and requests placement metadata if a prior notification was missed. Run start
and settlement notifications refresh the visible schedule page.

Clients also poll every two seconds while the Scheduled page or a running
scheduled session is visible,
with one request in flight. A save or action supersedes a refresh in flight
rather than waiting for it, and only a pending change disables the controls. Replies retain their device and request sequence.
Saved plans outlive the page, and UI state does not drive the timer.

## Deliberate limits

No continuation of existing sessions, automatic worktrees, daily timezone
rules, catch-up queue, automatic task retries, standalone daemon, cloud
execution, or scheduling of Codex backend tasks. Each scheduled run uses the
OpenSeek CLI. The application must be running and the selected project must
remain attached and accessible. History and logs persist until manually
managed; automated retention is future work.

## Validation

Native tests cover restart recovery, missed deadlines, four-process admission,
no overlap, Run now preserving paused/periodic plans, corrupt-state refusal,
CLI argument/log handling, cancellation, and timeout. Protocol tests cover
malformed timing and optional fields. Browser tests exercise create/edit,
failed-save draft retention, pause/run/stop, completed-session navigation and
mobile layout. Repository gates: `just check`, `just test`, `just build`.
