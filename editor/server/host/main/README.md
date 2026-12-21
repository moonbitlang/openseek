# server/host/main

The executable entry point for the reference workspace server. It is a `main`
package: it parses arguments and calls
`server/host.run_native_editor_server`, and owns no policy of its own.

Main packages deliberately keep a plain `README.md` rather than a literate
`README.mbt.md`, because a `.mbt.md` file in a main package is treated as a
black-box test input and trips the "blackbox tests in a main package"
deprecation. The tested contracts live one level down, in
`server/host/README.mbt.md` and `server/server/README.mbt.md`.

```mermaid
flowchart LR
  CLI["moon run server/host/main -- --root … --port …"] --> M["this package<br>argument parsing"]
  M --> H["server/host<br>run_native_editor_server"]
  H --> HTTP["HTTP: web/dist"]
  H --> WS["WebSocket: /protocol"]
```

## Running it

The recipe in the `justfile` is the supported entry point; it resolves the
asset directory and defaults before invoking this package.

```sh
moonx cli/just ROOT=. PORT=5173 dev      # build, serve, print Local/Network URLs
moonx cli/just HOST=127.0.0.1 dev        # restrict the listener to loopback
moonx cli/just HOST=0.0.0.0 BROWSE_ROOT=~/git dev  # scope the picker to ~/git
moonx cli/just TARGET=native dev         # opt into the native target (Wasm is default)
moonx cli/just ROOT=. PORT=5173 serve    # serve without rebuilding assets
```

**Warning:** the reference server has no authentication and exposes workspace
source files. `moonx cli/just dev` defaults to `HOST=0.0.0.0` and is intended
only for trusted LANs. With no `BROWSE_ROOT`, the repository picker may browse
the whole host filesystem on a loopback bind, but is disabled on every other
bind. An explicit `BROWSE_ROOT` enables the picker on either kind of bind and
confines listing and workspace switching to that realpathed directory and its
descendants. `ROOT` still selects the initially served workspace; if it lies
outside an explicit browse scope, the picker starts at `BROWSE_ROOT`.

Flags accepted after `--` are `--root`, `--host`, `--port`, `--asset-dir`,
`--moon-command`, and `--browse-root`. This module is a separate `moon.work`
member (`moonbitlang/editor-server`) supporting Wasm and native, with
`preferred_target = "wasm"`. The `justfile` mirrors that default through
`TARGET=wasm`; use `TARGET=native` only when the native target is required.
