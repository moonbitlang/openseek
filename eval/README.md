# OpenSeek evaluation harnesses

## Runners and support packages

- [`file_edit`](file_edit/README.md) runs the real agent against isolated file-editing fixtures.
- [`prompt_task`](prompt_task/README.md) runs repeated MoonBit tasks in isolated
  workspaces and validates the generated projects independently. See its README
  for task selection, concurrency, and reporting.
- [`ptc_prompt`](ptc_prompt/README.md) compares engines or prompt variants in
  bounded live trials, checking exact file contents and nested tool calls.
- [`tool_harness`](tool_harness/README.mbt.md) dispatches file, command, and
  control tools deterministically through `agent_tool.execute_tool_call`.
- [`report`](report/README.mbt.md) provides shared Markdown/JSON report rows,
  metrics, and file writing.
- [`session_analyzer`](session_analyzer/) analyzes recorded session logs.

Run the deterministic tests without live model trials:

```bash
moon test eval/report eval/tool_harness eval/file_edit/harness eval/prompt_task/harness
```

## Comparing runs

Use the same task bundle, public API scaffold, visible tests, time limits, and
network policy for each runner. Start each trial in a fresh workspace. Keep
private tests out of the agent's workspace and use them for independent scoring.

For prompt A/B trials, hold the model and step budget fixed. Run at least three
repetitions per variant before promoting a prompt change; use five when a task
is noisy. For agent comparisons, keep the prompt fixed and identify the model
and runner for each baseline.

Record at least:

- final public and private test results, separately
- elapsed wall time, model/API token usage, and cache hits and misses when available
- number of tool calls and repair loops after compiler or test failures
- whether the final diff changes the public API beyond the scaffold
- whether the agent submitted or finished before validation

## Reviewing behavior

Read the trace alongside the final test results. Look for repeated compiler
errors, guessed APIs, stale edits, invalid tool arguments, and `mbtx` snippets
that fail to build. Check whether the agent ran `moon check`, targeted
`moon test`, `moon fmt`, and task-specific CLI probes before finishing.

For CLI tasks, verify file and stdin modes, exit codes, JSON or JSON Lines
output, and clean separation of stdout and stderr. Compare the final summary
with the commands actually run and any unresolved failures.

Keep a prompt change only when it improves task outcomes and the behavior trace.
Do not promote a wording change that merely gets lucky on pass/fail while
increasing repeated tool errors, API guessing, or unverified final claims.

## References

- SWE-AGI repository: <https://github.com/moonbitlang/SWE-AGI>
- SWE-AGI task packaging: <https://github.com/moonbitlang/SWE-AGI/blob/main/tasks/README.md>
- SWE-AGI public/private evaluation protocol: <https://github.com/moonbitlang/SWE-AGI/blob/main/tasks/EVALUATION.md>
- SWE-AGI Docker runner and metrics: <https://github.com/moonbitlang/SWE-AGI/blob/main/docker/README.md>
