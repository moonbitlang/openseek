# Live DeepSeek CLI Documentation

Unlike [`tests/cram/cli.md`](../cram/cli.md), the examples here make **real**
DeepSeek API calls — there is no mocking. They live in a separate directory so
the offline suite can run in CI without credentials, while these are opt-in:

```bash
export DEEPSEEK=sk-...            # a real provider API key
moon cram test tests/live
```

`openseek run` prints its answer for a person. The machine-readable
stream is `openseek serve`: fed one `prompt` command on stdin, it runs that
turn, exits at stdin EOF, and writes one JSON object per line (JSONL) to
stdout. Instead of an
external tool such as `jq`, we parse that log with MoonBit itself: the published
[`moonbitlang/jsonl`](https://mooncakes.io/docs/moonbitlang/jsonl) package reads stdin
and hands back typed `Json` values, so the assertions are plain MoonBit `is`
pattern matches. Its `read_stdin` helper encapsulates `moonbitlang/async/stdio`,
so each script imports only `moonbitlang/jsonl` plus the `moonbitlang/async`
runtime that `read_stdin` drives; the entry point itself is a plain `fn main`,
whose async effect `moon` infers. The `grep '='` only
drops `moon`'s own dependency-resolution chatter, not any log content.

Every example gives the cheap Flash model a trivial, self-contained task and a
tiny step budget.

When the model emits assistant text, the stream may include one or more
`assistant_delta` events before the final `assistant_message`. Thinking-mode
runs may also emit `reasoning_delta` progress before the completed
`reasoning_message`; interactive clients render it live, while JSONL consumers
may ignore it. Tool-only responses, such as the forced `finish` examples below,
may skip content events and go straight to tool execution.

## `openseek run` Prints The Answer

`run` prints only the answer on stdout, once the turn finishes. Its progress
(the session, one line per tool call, and how the run ended) goes to stderr.

```mooncram
$ openseek.exe run --no-session --model deepseek-flash --max-steps 3 "Call the finish tool immediately with the answer DONE. Use no other tool." 2>/dev/null
DONE
```

## A Real Round Trip That Finishes

This proves two things from the real log: that the request reached DeepSeek and
came back with token accounting (`real_api_round_trip`), and that the model
invoked the `finish` tool with the requested answer (`finished_with_DONE`). The
`is` guards bind a field and test it in one condition — `n > 0.0` for the token
count, and a `=~ re"…"` regex match for the answer text.

```mooncram
$ printf '%s\n' '{"command":"prompt","content":"Call the finish tool immediately with the answer DONE. Use no other tool."}' | openseek.exe serve --model deepseek-flash --max-steps 3 2>/dev/null \
>   | moon run --target native -e '---
> import {
>   "moonbitlang/jsonl@0.2.0",
>   "moonbitlang/async",
> }
> ---
> 
> fn main {
>   let mut tokens_ok = false
>   let mut finished = false
>   for value in @jsonl.read_stdin() {
>     if value is { "prompt_tokens": Number(n, ..), .. } && n > 0.0 { tokens_ok = true }
>     if value is { "answer": String(answer), .. } && answer =~ re"DONE" { finished = true }
>   }
>   println("real_api_round_trip=\{tokens_ok}")
>   println("finished_with_DONE=\{finished}")
> }' 2>/dev/null \
>   | grep '='
real_api_round_trip=true
finished_with_DONE=true
```

## The Expected Lifecycle Events Appear

A minimal run emits an `agent_step`, a `usage` record once DeepSeek answers, and
an `agent_finished`. We collect the `"event"` values into a `Set`, which dedupes
and preserves insertion order — so printing it yields the lifecycle in the order
it occurred, the same `{agent_step, usage, agent_finished}` no matter how many
steps the run takes. The filter is a whitelist of exactly those lifecycle
events: the stream also carries content/reasoning payload events
(`assistant_delta`, `reasoning_message`, …) whose presence and count vary per
run, and asserting the full set would break every time the engine grows a new
event kind.

```mooncram
$ printf '%s\n' '{"command":"prompt","content":"Call the finish tool immediately with the answer DONE. Use no other tool."}' | openseek.exe serve --model deepseek-flash --max-steps 3 2>/dev/null \
>   | moon run --target native -e '---
> import {
>   "moonbitlang/jsonl@0.2.0",
>   "moonbitlang/async",
> }
> ---
> 
> fn main {
>   let lifecycle = ["agent_step", "usage", "agent_finished"]
>   let events = Set::new()
>   for value in @jsonl.read_stdin() {
>     if value is { "event": String(event), .. } && lifecycle.contains(event) {
>       events.add(event)
>     }
>   }
>   println("events=\{events}")
> }' 2>/dev/null \
>   | grep '='
events={agent_step, usage, agent_finished}
```

## Pulling A Value Out Of A Record

The `agent_finished` record carries the model's answer. A single pattern can
match the event tag and bind the answer at once, pulling the value straight out
of the log — here it is exactly what we asked the model to finish with.

```mooncram
$ printf '%s\n' '{"command":"prompt","content":"Call the finish tool immediately with the answer DONE. Use no other tool."}' | openseek.exe serve --model deepseek-flash --max-steps 3 2>/dev/null \
>   | moon run --target native -e '---
> import {
>   "moonbitlang/jsonl@0.2.0",
>   "moonbitlang/async",
> }
> ---
> 
> fn main {
>   for value in @jsonl.read_stdin() {
>     if value is { "event": String("agent_finished"), "answer": String(answer), .. } {
>       println("final_answer=\{answer}")
>     }
>   }
> }' 2>/dev/null \
>   | grep '='
final_answer=DONE
```

## Watching The Agent Use A Tool

The point of the agent is that it *acts*. When a task needs work, the model
calls one of the local tools and a `tool_result` record joins the stream. Here
the task forces the `mbtx` tool; we match the `tool_result` event together with
its `tool_name`, and use a regex on its `content` to confirm the snippet really
ran and its output flowed back.

```mooncram
$ printf '%s\n' '{"command":"prompt","content":"Use the mbtx tool to run a snippet that prints exactly: openseek-cram. Then call finish with the word done."}' | openseek.exe serve --model deepseek-flash --max-steps 6 2>/dev/null \
>   | moon run --target native -e '---
> import {
>   "moonbitlang/jsonl@0.2.0",
>   "moonbitlang/async",
> }
> ---
> 
> fn main {
>   let mut used_mbtx = false
>   let mut mbtx_output_seen = false
>   for value in @jsonl.read_stdin() {
>     if value is { "event": String("tool_result"), "tool_name": String("mbtx"), "content": String(out), .. } {
>       used_mbtx = true
>       if out =~ re"openseek-cram" { mbtx_output_seen = true }
>     }
>   }
>   println("used_mbtx=\{used_mbtx}")
>   println("mbtx_output_seen=\{mbtx_output_seen}")
> }' 2>/dev/null \
>   | grep '='
used_mbtx=true
mbtx_output_seen=true
```
