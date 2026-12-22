# OpenSeek Agent Improvement Guide

Start with a failed task, not a proposed prompt. Record the user's expected
outcome, the observed result, and the first point in the session where the
agent had enough information to act differently.

## Classify the failure

Use the transcript, tool results, and final workspace together. A plausible
final answer is weak evidence when the deliverable can be checked directly.

| Evidence | Likely failure | First change to try |
| --- | --- | --- |
| The agent never saw a required constraint. | Missing context | Surface the constraint at the decision point. |
| The constraint was visible, but the agent chose the wrong operation. | Tool selection | Clarify when to use each operation. |
| A reasonable call failed or gave misleading feedback. | Tool contract | Fix validation or the result shape. |
| The agent repeated a failed call without learning anything. | Recovery | Return the missing fact needed for a different attempt. |
| The agent declared success despite a broken deliverable. | Verification | Add an independent check of the user-visible outcome. |

Treat the classification as a hypothesis. Replay the smallest failing case
before editing a prompt. If the same valid call fails deterministically, fix
the tool rather than teaching the model a workaround.

## Validate meaning, not just execution

Design a fixture that separates the required behavior from a plausible wrong
implementation. For a file argument, choose a path that isn't valid JSON and
put valid JSON inside the file. A passing probe then demonstrates that the
program read the contents rather than parsing the argument itself.

For a CLI, probe the delivered executable. `moon run` can mask differences in
exit status or diagnostics. Check these independently:

- **Exit status:** distinguish success, expected rejection, and execution failure
  according to the command's contract.
- **Stdout:** parse the entire response, check the number of records, and assert
  the fields that carry meaning. A valid JSON prefix can hide trailing debug text.
- **Stderr:** verify the permitted diagnostics. An expected input error should
  identify the bad input without exposing a panic or stack trace.

For tools that change files, compare the resulting workspace with the expected
state, including files that must remain untouched. Do not rely on the tool's
own success message as the oracle.

## Make guardrails useful for recovery

Prefer a precise error at the point of failure to a permanent prompt warning.
Give the agent enough information to choose its next action: what failed, what
was expected, and what it can inspect or correct. Distinguish a retryable
failure from a rejected request that requires different arguments.

Bound output without concealing evidence. For a failed edit, show the nearest
match and whether the file changed since the last read. For long results,
mark omissions and offer a way to retrieve more. Check that the guardrail
still permits a valid alternative, not just that it blocks the original mistake.

## Evaluate before shipping

1. **Freeze a baseline.** Save the task, initial workspace, model settings,
   budget, and independent success checks. Include a nearby case that already
   works and a case not used to design the fix.
2. **Change one variable.** Compare the candidate prompt or tool against the
   baseline on fresh copies of the same fixtures. Use the [tool harness](../../eval/tool_harness/)
   for deterministic behavior and [file-edit trials](../../eval/file_edit/)
   for model decisions about edits.
3. **Repeat model trials.** Report successes out of attempts, not just the best
   transcript. Compare retries, context use, and premature stops alongside
   task completion. Separate infrastructure failures from agent mistakes.
4. **Review regressions.** Inspect changed outcomes, including new failures on
   previously passing tasks. Keep the change only when the evidence supports
   the intended improvement and the trade-offs are acceptable.

Record the smallest reproducer, the observed mismatch, and the before/after
results. State which cases remain untested so the next evaluation can target them.
