# moonbitlang/openseek_tui

The interactive terminal UI for [OpenSeek](https://github.com/moonbitlang/openseek):
the `openseek_tui` binary. It is a scrolling transcript with a live composer
that drives the headless `openseek` engine over its JSONL protocol — streamed
answer text appears live on the activity line, each turn's reasoning is kept as
a dim `✻` transcript aside above its answer, and tool results land as `⏺`
blocks. Pressing Enter while a task runs steers it mid-turn; Ctrl-C cancels the
turn.

The UI runs no agent code itself. The engine is the separate `openseek` binary
built from the root of this repository. This module imports
`moonbitlang/openseek` for the agent, session, and provider packages and
`moonbitlang/openseek_protocol` for the wire contract; it is a member of the
repository's `moon.work`, so it builds against this checkout's copies of both,
while the published package resolves them from mooncakes.

## Running it

You need the [MoonBit toolchain](https://www.moonbitlang.com/download), which
provides `moon`, `moonrun`, and `moonx`. The engine is not installed separately:
the UI runs the `moonbitlang/openseek` release it was built against through
`moonx`.

Once a release with the root executable is published, launch it with
`moonx moonbitlang/openseek_tui`.

Run the wasm target locally through `moonrun` from the repository root:

```bash
git clone https://github.com/moonbitlang/openseek && cd openseek
export DEEPSEEK=sk-...
moon run --target wasm openseek_tui

# Pass TUI options after --.
moon run --target wasm openseek_tui -- --continue
```

The native target is also supported and remains the default when `--target`
is omitted. To install a native executable from the repository root:

```bash
moon build --target native --release openseek_tui
cp _build/native/release/build/moonbitlang/openseek_tui/openseek_tui.exe ~/.moon/bin/openseek_tui
openseek_tui
```

On both targets, `tty` launches its bundled sidecar for the host platform to
open the controlling terminal, manage raw mode, and report resize events.
UI input and drawing use that terminal independently of stdin and stdout.
Redirecting either stream still allows interaction when a controlling terminal
is available. If the terminal cannot be opened, startup reports the error and
exits.

On Windows, use the native build when engine descendant-process cleanup is
required. The wasm target uses direct-child cancellation; see
[process-tree behavior](cmd/tui/internal/process_tree/README.mbt.md).

**The engine.** With no `--engine`, the UI spawns
`moonx moonbitlang/openseek@<version> serve …`, where `<version>` is the
`moonbitlang/openseek` release imported in `moon.mod` (a test keeps the two
equal), so the engine always speaks the protocol and session format the UI was
compiled against. The first launch downloads that release's published
linear-Wasm build from mooncakes.io (so it needs the network) and caches it;
later launches start from the cache. The engine is probed with `--help` before
the UI takes over the terminal, so a missing `moonx` or a failed download is
reported up front. Pass `--engine <path>` to run a different engine binary
instead, such as a local openseek build. A path ending in `.wasm` is run
with `moonrun`: `moonrun <path> -- serve …`.

**Sessions.** Every launch converses in a durable session under
`--session-root` (default `.openseek/`), interoperable with the CLI's own
sessions:

- `openseek_tui --continue` resumes the most recently active session.
- `openseek_tui --session <id>` resumes (or creates) a specific one.
- `openseek_tui --prompt "…"` sends an initial prompt once the UI opens.
- `openseek_tui -C <dir>` runs as if started in `<dir>`: it becomes the
  workspace, and a relative `--session-root` or `--engine` path resolves
  against it.
- `openseek sessions list` (the engine CLI) shows what is resumable.

The shared engine options (`--api-key`, `--model`, `--api-url`, `--max-steps`,
`--thinking`, `--session`, `--session-root`) are the same ones `openseek run`
takes; `openseek_tui --help` lists them all.

`--system-prompt-file` and `--system-prompt-addendum-file` choose the system
prompt of the session this launch creates, with the engine's own semantics: the
prompt is written into a new session's header, and a resumed session keeps the
one it stored. The launch therefore refuses them for a session that already
exists — with `--continue`, or with a `--session` id already in the store —
rather than letting the files be ignored, and points at the fork that changes a
conversation's prompt:

```bash
openseek sessions fork <id> --as <new-id> --session-root <root> --system-prompt-file prompt.md
openseek_tui --session <new-id> --session-root <root>
```

## Packages

| Package | Purpose | README |
| --- | --- | --- |
| `moonbitlang/openseek_tui` | The executable: parses argv and hands the parsed matches to `cmd/tui`. | — |
| `moonbitlang/openseek_tui/cmd/tui` | The OpenSeek terminal UI: engine spawn and protocol handling, transcript model, slash commands, session resume. | [`cmd/tui/README.md`](cmd/tui/README.md) |
| `moonbitlang/openseek_tui/tui` (+ `core`, `doc`, `style`, `slash`, `completion`) | Reusable terminal-UI framework (transcript, composer, rendering) the OpenSeek UI is built on. Agent-agnostic. | [`tui/README.md`](tui/README.md) |

## Development

The repository's root gates (`moonx cli/just check`, `moonx cli/just test`)
cover this module along with the rest of the workspace. From the repository
root, to work on the UI alone:

```bash
moon check --target wasm --deny-warn $(git ls-files -- 'openseek_tui/*moon.pkg' | xargs -n1 dirname)
moon test --target wasm $(git ls-files -- 'openseek_tui/*moon.pkg' | xargs -n1 dirname)
moon build --target wasm openseek_tui
moon check --target native --deny-warn $(git ls-files -- 'openseek_tui/*moon.pkg' | xargs -n1 dirname)
moon test --target native $(git ls-files -- 'openseek_tui/*moon.pkg' | xargs -n1 dirname)
moon cram test openseek_tui/tests/cram   # verified CLI docs: tests/cram/tui.md
moon info $(git ls-files -- 'openseek_tui/*moon.pkg' | xargs -n1 dirname)
moon fmt $(git ls-files -- 'openseek_tui/*moon.pkg' | xargs -n1 dirname)
```

A plain `moon test` tests every workspace member, not just this module.

`tests/cram/tui.md` is executable documentation of the `openseek_tui` command
line (help banner, argument errors, the engine preflight). It runs offline and
needs no API key.

**Running the checkout's engine.** The workspace only changes what the UI
compiles against; on its own the UI still spawns the pinned release through
`moonx`, which may speak an older protocol than the one it was built against.
From the repository root, `moonx cli/just tui` builds the wasm UI and the wasm
engine and runs them under `moonrun`, with `--engine` pointing at this
checkout's `openseek.wasm` (flags pass through, e.g.
`moonx cli/just tui --continue`, `moonx cli/just tui -C ../other-project`). Wasm
incremental rebuilds skip the native link, so this is the edit-and-rerun loop.

To do the same by hand, including before that engine version is published:

```bash
moon build . openseek_tui --target wasm
moonrun _build/wasm/debug/build/moonbitlang/openseek_tui/openseek_tui.wasm -- \
  --engine "$PWD/_build/wasm/debug/build/moonbitlang/openseek/openseek.wasm"
```

## Publishing

The module is published to mooncakes as `moonbitlang/openseek_tui` by the
repository's `Publish Mooncakes` workflow
(`.github/workflows/publish-mooncakes.yml`, dispatched manually with
`module=openseek_tui`) using the organization's mooncakes token.

It is released in lockstep with the engine: `moonbitlang/openseek_tui@X`
imports and runs `moonbitlang/openseek@X`. The release PR that bumps the root
`moon.mod` to `X` also sets `VERSION` in `version/version.mbt`, this module's
`version` and `moonbitlang/openseek` import, `EngineModuleVersion` in
`cmd/tui/main.mbt`, and the cram fixtures to `X` (tests and a CI step fail
until they agree). The workflow checks the staged package against the registry,
so dispatch it after publishing `protocol` (when the protocol changed) and
`root`, and check that the engine release has a published linear-Wasm build,
since that is what `moonx` downloads.

## History

The UI was extracted from this repository on 2026-09-03 into
[moonbitlang/openseek_tui](https://github.com/moonbitlang/openseek_tui) with
`git filter-repo`, keeping the history of `tui/`, `cmd/tui/`,
`cmd/openseek_tui/`, and `tests/cram/tui.md`. It was merged back into
`openseek_tui/` on 2026-10-21, again with its history, as a `moon.work` member
so that engine and protocol changes are built and tested against it in the same
change. PR numbers in its commit messages from that period refer to
moonbitlang/openseek_tui.

## License

Apache-2.0, see [LICENSE](LICENSE).
