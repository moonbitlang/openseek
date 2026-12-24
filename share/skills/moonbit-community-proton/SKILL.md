---
name: proton
description: Build MoonBit desktop apps with Proton. Use when scaffolding a Proton app, editing proton.project.json, connecting a web or Rabbita frontend to native MoonBit commands and events, managing windows or desktop capabilities, or running and packaging with proton_cli.
---

# Build a Proton desktop app

## 1. Scaffold or align the project

For an existing app, read `proton.project.json` first to locate its native entry package, frontend commands, packaging metadata, and host overrides.

For a new app, create it outside any unrelated `moon.work`. With `proton_cli` installed:

```sh
proton_cli new my-app                     # Isomorphic: shared + Rabbita frontend + native backend
proton_cli new my-app --template minimal  # Minimal: single native module with inline HTML
```

Or scaffold directly without installing the CLI first (`--user` replaces `--author`):

```sh
moonx moonbit-community/moon-new my-app \
  --template moonbit-community/proton --branch main --subdir templates/isomorphic
```

Use `--subdir templates/minimal` for the minimal template. Read the Proton version `<version>` from `moon.mod` (`backend/moon.mod` in `isomorphic`), run `moon update`, and keep every `moonbit-community/proton*` dependency and `moon install moonbit-community/proton_cli@<version>` on that same lockstep release.

Use the MoonBit `latest` toolchain with bundled `moonbitlang/core/async` and `.mbtx` prebuild script support (`moon version --all`). Native builds run `.mbtx` hooks directly with MoonBit; Node.js, npm, and `moonbit-community/warren` (at the version in the template README) are required only when the frontend uses them.

## 2. Configure `proton.project.json`

`proton.project.json` accepts only five top-level keys: `identifier`, `backend`, `frontend`, `package`, and `platforms` (unknown fields fail decoding). Set a unique reverse-DNS `identifier` and `package.product_name` before distribution.

- `frontend.before_dev` is `{ "program": "...", "args": [...] }` and launches the executable directly without a shell (`"&&"` in `args` is passed literally). Wrap shell pipelines explicitly (`{ "program": "sh", "args": ["-c", "..."] }` on Unix, or `{ "program": "cmd.exe", "args": ["/d", "/c", "npm.cmd", "run", "dev"] }` on Windows). Override at the CLI with `--command <prog>` and repeatable `--command-arg <arg>`.
- `frontend.before_build` and `package.prepare` are shell command strings. `frontend.*` commands run in `frontend.path` (defaulting to the configuration directory); `package.prepare` always runs in the configuration directory.
- Host overrides live under root `platforms.{macos,windows,linux}`. Object sections merge field-by-field, while arrays (`formats`, `icons`, `resources`, `sign.binaries`, `url_schemes`, `document_types`, `before_dev.args`) replace the common array completely.

See `proton_cli dev --help`, `proton_cli package --help`, and the [configuration reference](https://moonbit-community.github.io/proton/configuration/project.html) for all fields and CLI overrides.

## 3. Implement native and frontend features

### Entry point and lifecycle

Packages using `async fn main` or `moonbitlang/core/async` require `options("allow-experimental-packages": true)` in `moon.pkg`. Configure `App` with cascade `..` calls (`Unit`-returning setters) and finish with `.run_or_abort()` or `.run()`:

```moonbit
///|
async fn main {
  @proton.html("Hello Proton", "<h1>Hello from MoonBit</h1>", width=960, height=640)
  ..config(@proton.load_config())
  .run_or_abort()
}
```

Use `@proton.asset` for built frontend HTML (such as `"frontend/dist/index.html"` in `isomorphic`; `proton_cli dev` automatically overrides the primary entry with `frontend.dev_url`), `@proton.file` for local HTML files, or `@proton.url` for remote URLs. Register teardown immediately with `context.add_cleanup(...)` inside `..setup(...)` or `..setup_window(...)`.

### Commands, events, and live state

1. Declare `#derive(ToJson, FromJson)` payloads and `@proton_contract.command` / `@proton_contract.event` descriptors in `shared/` so both `js` and `native` targets import the same typed contract. Model expected business rejections as variants on the reply enum rather than transport errors.
2. Bind native handlers explicitly with `registrar.bind` inside `..commands(...)` in `backend/` (no codegen build rule required).
3. From Rabbita, call mutations via `@proton_rabbita.invoke` and back live reads with `@query.create(cmd, initial=..., invalidated_by=event)` (`moonbit-community/proton_rabbita/query`) so listener readiness, cancellation, and request generations stay out of `Model`. Non-Rabbita MoonBit JS frontends use `@proton_client.invoke` and `@proton_client.subscribe`. Save `context.events()` per window in `setup_window` and remove it in `context.add_cleanup`; events notify explicit destinations rather than broadcasting globally. The native bridge exists only inside the Proton desktop window, not when opening `dev_url` in an external browser. ([Todo walkthrough](https://moonbit-community.github.io/proton/tutorial/isomorphic.html), [inline HTML/JS tutorial](https://moonbit-community.github.io/proton/tutorial/commands-events.html))

### OS capabilities and multi-window permissions

- `moonbit-community/proton_ext` is **native-only** (`[native]`). Add it to `backend/moon.mod` (or root `moon.mod` in `minimal`), never to a `js`-only `frontend/moon.mod`. In an isomorphic MoonBit app, perform host work inside a backend handler bound to your own `shared/` command; when exposing built-in extension capabilities directly to renderer pages, install and scope them on `App` with `..capability(...)` ([capabilities tutorial](https://moonbit-community.github.io/proton/tutorial/capabilities.html)).
- Relative `@fs.PermissionRoot` paths resolve against `@proton.resource_dir()`, which is not a persistent writable store in packaged apps. Resolve persistent user data via `app.data_dir()` (`AppPathKind::UserData`, called on `App` after `..config(...)` / `..identifier(...)`; create the directory on disk before writing).
- `..commands(..., targets?)` and `..capability(..., targets?)` grant only `main` by default. Secondary (`..add_window(id, config)`) and dynamic (`context.windows().create(id, config)`) windows need explicit `RendererTarget` grants without overlapping exact and prefix rules.

After adding dependencies and running `moon check --target native` (under `backend/` in `isomorphic`), inspect `.mooncakes/moonbit-community/proton*/` (`pkg.generated.mbti` and `README.md`) or query symbols from that module with `moon ide doc --target native "<query>"`. See the [application API reference](https://moonbit-community.github.io/proton/introduction/application-api.html) for window, view, menu, lifecycle, and update contracts.

## 4. Verify, run, and package

Run CLI commands from the directory containing `proton.project.json`:

1. **Check and test:** Run `moon check --target native` (`minimal`) or `moon check --target js,native` (`isomorphic`). When changing isomorphic contracts or state, run `moon -C backend test todo --target native` (or the relevant backend package) and `moon -C frontend test --target js`.
2. **Exercise in dev:** Run `proton_cli dev`. First use automatically downloads the release-matched CEF runtime and builds `cef_process` into `~/.proton/`. Restart `proton_cli dev` after backend changes. Use `proton_cli setup` before direct `moon` commands, and `proton_cli doctor` for read-only diagnostics.
3. **Package and launch:** Stop `dev`, inspect the read-only plan, then build and launch the packaged artifact with the dev server stopped:

```sh
proton_cli package --release --dry-run
proton_cli package --release --format app   # macOS/Windows fast unsigned local acceptance
```

Omit `--format app` to build all host defaults (`app` + `zip` on macOS/Windows; `appimage` on Linux). Default templates ship no icons, so Linux `appimage` packaging requires adding a PNG to `package.icons` and having `appimagetool` on `PATH` first. `--release` does not sign; check `proton_cli package --help` and the [packaging reference](https://moonbit-community.github.io/proton/command-line-interface/packaging.html) for icons, Windows NSIS options, signing/notarization, and update manifests.
