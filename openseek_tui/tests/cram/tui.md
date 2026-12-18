# Verified OpenSeek TUI CLI Documentation

These examples are executed by `moon cram test tests/cram`. The Moon wrapper
builds the native executable at the module root and exposes its executable on
`PATH` as `openseek_tui.exe`. `openseek_tui` is the dedicated interactive
terminal UI binary; an initial prompt is passed with `--prompt` (there is no
free-form positional). The engine it spawns is, by default, the pinned
`moonbitlang/openseek` release run through `moonx`; these examples stand in a
stub for it and never launch a real engine.

These commands are offline: they exercise the argument parser, engine-usability
preflight, and terminal-open failures before the terminal UI starts. The
terminal-open examples use Linux's `setsid --wait` to run without a controlling
terminal, even when the test runner has one. The suite needs no API key or TTY
and makes no network calls.

## Help Banner

`openseek_tui --help` prints the UI's options and exits successfully.

```mooncram
$ openseek_tui.exe --help
Usage: openseek_tui [options]

OpenSeek terminal UI.

Options:
  -h, --help                                                   Show help information.
  -V, --version                                                Show version information.
  --continue                                                   Resume the most recently active session in --session-root.
  --provider <provider>                                        Chat authentication provider: leave empty for API-key providers, or openai-oauth for ChatGPT Plus/Pro OAuth. [env: OPENSEEK_PROVIDER] [default: ]
  --api-key <api-key>                                          API key for the selected chat provider. [env: OPENSEEK_API_KEY] [default: ]
  --model <model>                                              Chat model: deepseek-flash, deepseek-v4-pro, kimi-k2.7-code, kimi-k2.7-code-highspeed, glm-5.3, glm-5.3-flash, or any model id configured in Settings. [env: OPENSEEK_MODEL] [default: deepseek-flash]
  --api-url <api-url>                                          OpenAI-compatible chat completions endpoint. [env: OPENSEEK_API_URL] [default: ]
  --retry-attempts <retry-attempts>                            Total tries per model request before giving up on a retryable failure (429, 5xx, or a transport error); 1 disables retrying. Omit for the client default. [env: OPENSEEK_RETRY_ATTEMPTS]
  --retry-backoff-ms <retry-backoff-ms>                        Initial retry delay in milliseconds (default 500). The delay doubles up to 60s. [env: OPENSEEK_RETRY_BACKOFF_MS]
  --max-steps <max-steps>                                      Maximum agent steps per turn; omit to bound turns by the model's context window instead (a checkpoint summary carries each turn into the next). [env: OPENSEEK_MAX_STEPS]
  --max-context-continuations <max-context-continuations>      Maximum automatic context-checkpoint continuations per turn (0 stops at the first context window; omit for the engine default of 20). [env: OPENSEEK_MAX_CONTEXT_CONTINUATIONS]
  --compaction-limit <compaction-limit>                        Soft token threshold that triggers automatic context compaction at step boundaries (capped by the model's default 70% context-window ceiling). [env: OPENSEEK_COMPACTION_LIMIT]
  --thinking <thinking>                                        Model thinking mode: no, high, or max; GLM maps no to low effort. [env: OPENSEEK_THINKING] [default: high]
  --reasoning-effort <reasoning-effort>                        Explicit model-native reasoning effort for OpenAI OAuth models (e.g. low, medium, high, xhigh, max, ultra). [env: OPENSEEK_REASONING_EFFORT] [default: ]
  --session <session>                                          Create or resume this durable session id.
  --session-root <session-root>                                Directory containing durable OpenSeek sessions. [default: .openseek]
  --engine <engine>                                            Agent engine command to spawn instead of the default (moonx running the pinned moonbitlang/openseek release); it must speak the serve JSONL protocol.
  --prompt <prompt>                                            Initial prompt to send once the UI opens.
  --system-prompt-file <system-prompt-file>                    Read the system prompt of the session this launch creates from this file instead of the built-in prompt; a session that already exists keeps the prompt it stored.
  --system-prompt-addendum-file <system-prompt-addendum-file>  Append this file to the system prompt of the session this launch creates; a session that already exists keeps the prompt it stored.
  -C, --change-directory <change-directory>                    Run as if started in this directory: it becomes the workspace, and a relative --session-root or --engine path resolves against it.
```

## Version

`openseek_tui --version` prints the TUI version alongside its pinned `openseek`
engine version and exits successfully.

```mooncram
$ openseek_tui.exe --version
openseek_tui 0.9.3 (openseek 0.9.3)
```

## API Key Is Required

With no `--api-key` flag and no `DEEPSEEK` in the environment, the UI reports the
missing key on stderr and exits non-zero — before the terminal UI ever starts.
(The key is validated in the UI path rather than via argparse `required`, so the
engine can stay key-optional for offline subcommands like `sessions list`.) The
message names the model that wanted a key, not the variable that would have
supplied one; see [`cli.md`](cli.md) for which variable that is.

```mooncram
$ sh <<'EOF'
> stdout=$(mktemp)
> stderr=$(mktemp)
> if env -u DEEPSEEK -u KIMI -u OPENSEEK_MODEL openseek_tui.exe > "$stdout" 2> "$stderr"; then echo exit-zero; else echo exit-non-zero; fi
> sed -n '1p' "$stderr"
> if test -s "$stdout"; then echo stdout-not-empty; else echo stdout-empty; fi
> rm -f "$stdout" "$stderr"
> EOF
exit-non-zero
error: an API key is required for deepseek-flash: pass --api-key
stdout-empty
```

## Unknown Options Are Rejected

Option-looking tokens are validated by the parser before the UI starts.

```mooncram
$ sh <<'EOF'
> stdout=$(mktemp)
> stderr=$(mktemp)
> if env DEEPSEEK=test-key openseek_tui.exe --xxy he > "$stdout" 2> "$stderr"; then echo exit-zero; else echo exit-non-zero; fi
> sed -n '1p' "$stderr"
> if test -s "$stdout"; then echo stdout-not-empty; else echo stdout-empty; fi
> rm -f "$stdout" "$stderr"
> EOF
exit-non-zero
error: unexpected argument '--xxy' found
stdout-empty
```

## The Engine Is Probed Before The UI Starts

The UI spawns its engine in `serve` mode and probes it with `--help` first. A
missing engine fails fast, before the UI takes over the terminal.

```mooncram
$ env DEEPSEEK=test-key openseek_tui.exe --engine openseek-not-a-real-binary
error: engine 'openseek-not-a-real-binary' is not usable: it must be on PATH, executable, and accept `--help` (exit 0) the way openseek does.
Pass --engine <path> to a working openseek binary, or omit --engine to run the pinned release through moonx.
[1]
```

Once an explicit `--engine` passes `--help`, the UI also asks it for
`--version` (best-effort; non-zero exit or unrecognized output never blocks
startup) so the startup banner and `/status` display the engine's actual
version.

```mooncram
$ sh <<'EOF'
> bin=$(mktemp -d)
> cat > "$bin/fake-engine" <<ENGINE
> #!/bin/sh
> echo "\$@" >> "$bin/args"
> if [ "\$1" = "--version" ]; then echo "openseek 0.9.0"; fi
> exit 0
> ENGINE
> chmod +x "$bin/fake-engine"
> if env DEEPSEEK=test-key setsid --wait openseek_tui.exe --engine "$bin/fake-engine" > "$bin/stdout" 2> "$bin/stderr"; then echo exit-zero; else echo exit-non-zero; fi
> cat "$bin/args"
> rm -rf "$bin"
> EOF
exit-non-zero
--help
--version
```

## The Default Engine Is The Pinned Release Under `moonx`

With no `--engine`, `openseek_tui` runs `moonx moonbitlang/openseek@<version>`,
the release this module is compiled against, so the engine always speaks the
protocol the UI expects. A stub `moonx` on `PATH` records its arguments: the
preflight passes the pinned coordinate plus `--help`, then the launch tries to
open the controlling terminal. Running in a new session makes that open fail,
so this example never takes over the test runner's terminal. The native tty
backend reports the operating system error on stderr.

```mooncram
$ sh <<'EOF'
> bin=$(mktemp -d)
> printf '#!/bin/sh\necho "$@" >> "%s/args"\nexit 0\n' "$bin" > "$bin/moonx"
> chmod +x "$bin/moonx"
> if PATH="$bin:$PATH" env LC_ALL=C DEEPSEEK=test-key setsid --wait openseek_tui.exe > "$bin/stdout" 2> "$bin/stderr"; then echo exit-zero; else echo exit-non-zero; fi
> cat "$bin/stderr"
> if test -s "$bin/stdout"; then echo stdout-not-empty; else echo stdout-empty; fi
> cat "$bin/args"
> rm -rf "$bin"
> EOF
exit-non-zero
error: @tty.open(): "/dev/tty": No such device or address
stdout-empty
moonbitlang/openseek@0.9.3 --help
```

Without `moonx` on `PATH` (no MoonBit toolchain), the preflight says so.

```mooncram
$ sh <<'EOF'
> ui=$(command -v openseek_tui.exe)
> env -i PATH=/usr/bin:/bin DEEPSEEK=test-key "$ui"
> EOF
error: engine 'moonx moonbitlang/openseek@0.9.3' is not usable: `moonx` was not found on PATH.
The default engine runs through moonx, part of the MoonBit toolchain; its first launch downloads the pinned openseek release, so it needs network access to mooncakes.io.
Install MoonBit, or pass --engine <path> to an openseek binary.
[1]
```

When `moonx` runs but cannot produce the engine (say, the first launch is
offline), the tail of its output is quoted so the cause is visible.

```mooncram
$ sh <<'EOF'
> bin=$(mktemp -d)
> printf '#!/bin/sh\necho "fetching moonbitlang/openseek@0.9.3"\necho "error: failed to download from mooncakes.io" >&2\nexit 1\n' > "$bin/moonx"
> chmod +x "$bin/moonx"
> PATH="$bin:$PATH" env DEEPSEEK=test-key openseek_tui.exe
> status=$?
> rm -rf "$bin"
> exit $status
> EOF
error: engine 'moonx moonbitlang/openseek@0.9.3' is not usable: `--help` exited with code 1.
Its output ended with:
  fetching moonbitlang/openseek@0.9.3
  error: failed to download from mooncakes.io
The default engine runs through moonx, part of the MoonBit toolchain; its first launch downloads the pinned openseek release, so it needs network access to mooncakes.io.
Install MoonBit, or pass --engine <path> to an openseek binary.
[1]
```

## An Initial Prompt Comes From `--prompt`

`--prompt` supplies the first message. It parses and reaches the engine preflight
(shown here failing deterministically on a missing engine), which proves the
prompt path is wired — there is no free-form positional.

```mooncram
$ env DEEPSEEK=test-key openseek_tui.exe --engine does-not-exist --prompt "inspect project"
error: engine 'does-not-exist' is not usable: it must be on PATH, executable, and accept `--help` (exit 0) the way openseek does.
Pass --engine <path> to a working openseek binary, or omit --engine to run the pinned release through moonx.
[1]
```

## A Custom System Prompt Comes From The Prompt File Flags

`--system-prompt-file` replaces the built-in prompt and
`--system-prompt-addendum-file` appends to it, for the session this launch
creates. Both parse and reach the engine preflight here, which fails
deterministically on a missing engine.

```mooncram
$ env DEEPSEEK=test-key openseek_tui.exe --engine does-not-exist --system-prompt-file prompt.md --system-prompt-addendum-file addendum.md
error: engine 'does-not-exist' is not usable: it must be on PATH, executable, and accept `--help` (exit 0) the way openseek does.
Pass --engine <path> to a working openseek binary, or omit --engine to run the pinned release through moonx.
[1]
```

The prompt is written into a new session's header, so a session that already
exists keeps the one it stored. Naming one with an existing `--session` is
refused before the engine runs, pointing at the fork that changes it. The
paths inside that hint are this machine's, so they are normalized here.

```mooncram
$ sh <<'EOF'
> root=$(mktemp -d)
> mkdir -p "$root/sessions/demo"
> printf '{"version":1,"id":"demo","system_prompt":"system"}\n' > "$root/sessions/demo/openseek_session-demo.jsonl"
> stderr=$(mktemp)
> env DEEPSEEK=test-key openseek_tui.exe --session demo --session-root "$root" --system-prompt-file prompt.md > /dev/null 2> "$stderr"
> status=$?
> sed -E 's#--dir [^ ]+ --session-root [^ ]+#--dir <workspace> --session-root <root>#' "$stderr"
> echo "status=$status"
> rm -rf "$root" "$stderr"
> EOF
error: --system-prompt-file applies only when this launch creates the session, and session demo already exists with the system prompt it stored. Fork it to change the prompt:
  openseek sessions fork demo --as <new-id> --dir <workspace> --session-root <root> --system-prompt-file <file>
status=1
```

`--continue` resolves to the same stored session and is refused the same way;
the hint repeats the addendum flag when that is what was given.

```mooncram
$ sh <<'EOF'
> root=$(mktemp -d)
> mkdir -p "$root/sessions/demo"
> printf '{"version":1,"id":"demo","system_prompt":"system"}\n' > "$root/sessions/demo/openseek_session-demo.jsonl"
> stderr=$(mktemp)
> env DEEPSEEK=test-key openseek_tui.exe --continue --session-root "$root" --system-prompt-addendum-file addendum.md > /dev/null 2> "$stderr"
> status=$?
> sed -E 's#--dir [^ ]+ --session-root [^ ]+#--dir <workspace> --session-root <root>#' "$stderr"
> echo "status=$status"
> rm -rf "$root" "$stderr"
> EOF
error: --system-prompt-addendum-file applies only when this launch creates the session, and session demo already exists with the system prompt it stored. Fork it to change the prompt:
  openseek sessions fork demo --as <new-id> --dir <workspace> --session-root <root> --system-prompt-addendum-file <file>
status=1
```
