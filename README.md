# moonbitlang/openseek

OpenSeek is a coding agent written in MoonBit. It connects a chat model to
workspace tools, runs commands, edits files, and records sessions you can
resume. Use it from a terminal, automate it with the CLI, or connect a desktop
or mobile client to the same engine.

## Quick start

Install the [MoonBit toolchain](https://www.moonbitlang.com/download/), then
open a terminal in the project you want the agent to work on. `moonx` fetches
and caches the published Wasm executable. You don't need an OpenSeek checkout.

### Set up and run a task

```sh
moonx moonbitlang/openseek setup
```

`setup` installs bundled `rg` and missing dependencies under `~/.moon` and
`~/.openseek`. Configure your model credentials separately. For example, with
a DeepSeek API key:

```sh
export DEEPSEEK='sk-...'
moonx moonbitlang/openseek run 'Inspect this project and summarize how to run its tests.'
```

`run` writes the answer to stdout and progress, including the session ID, to
stderr. You can redirect the answer to a file. Check the exit status before
using it: a run that stops early exits nonzero.

### Work interactively

For an interactive conversation, launch the terminal UI in the same project:

```sh
moonx moonbitlang/openseek_tui
```

The TUI starts the engine for you. For a graphical client, see the build and
connection instructions for [Desktop](desktop/README.md),
[Android](android/README.md), or [iOS](ios/README.md).

### Resume a session

The CLI and TUI share recorded sessions under the workspace's `.openseek/`
directory. List them, then use an ID from the listing to continue:

```sh
moonx moonbitlang/openseek sessions list
moonx moonbitlang/openseek run --session 'ID_FROM_LIST' 'Continue the investigation.'
```

To follow a run in the [browser viewer](inspect/README.md), add `--inspect`
to `run`. The viewer reads the session log, so it requires recording.

### Drive the engine from another program

Start a long-lived session with `serve`:

```sh
moonx moonbitlang/openseek serve
```

Send one JSON command per line on stdin. For example:

```json
{"command":"prompt","content":"Summarize the changes in this workspace."}
```

Read [typed JSONL events](protocol/README.mbt.md) from stdout. Keep stdin open
while the engine works: EOF shuts down the server. For a single task with a
structured result, see [run requests and results](docs/protocols/run-result.md).

For the current command reference, use `openseek --help` or
`moonx moonbitlang/openseek --help`. The [executable CLI examples](tests/cram/cli.md)
show the behavior checked in CI.

## Repository map

| Area | Start here |
| --- | --- |
| System design | [Architecture](docs/architecture.md) and [documentation index](docs/README.md) |
| Engine | [CLI and session orchestration](internal/openseek/) and [agent turn loop](agent/) |
| Tools and integrations | [Workspace tools](agent_tool/) and [MCP](mcp/README.md) |
| Session history and streaming | [Session log](agent_session/) and [wire protocol](protocol/) |
| Terminal | [Interactive TUI](openseek_tui/) |
| Desktop | [Desktop host and shared frontend](desktop/) |
| Mobile | [Android](android/) and [iOS](ios/) shells |
| Editor | [Editor library and browser tests](editor/) |

## Develop from a checkout

From the repository root, use `moon run . --` in place of
`moonx moonbitlang/openseek` to exercise the local CLI. Use `moonx cli/just tui`
to run the local TUI and engine together. MoonBit fetches the `cli/just`
runner on first use.

```sh
moon run . -- --help
moon check
moon test agent
```

For workspace-wide checks across targets, use the root [justfile](justfile):

```sh
moonx cli/just check   # Native and JS checks, including formatting
moonx cli/just test    # Workspace tests, CLI examples, and integration tests
moonx cli/just build   # Native and JS builds
```

The root [workspace](moon.work) excludes the Proton window host in
`desktop/app`. Its checks require the CEF runtime (`moonx cli/just cef-setup`, then
`moonx cli/just desktop-app-check`). Browser suites also run separately; see the
[editor guide](editor/README.md).

For focused checks, see [contributor guidance](AGENTS.md). When changing
agent prompts or tools, use the [agent improvement guide](docs/guides/agent-improvement.md)
to compare behavior before and after the change.
