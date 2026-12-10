---
name: proton
description: Build MoonBit desktop apps with Proton. Use when scaffolding a Proton app, connecting a web frontend to native MoonBit commands or events, granting desktop capabilities, or packaging a project with proton_cli.
---

# Build a Proton desktop app

## Start from the right template

For an existing app, start at its `proton.project.json`. It identifies the native entry package, frontend commands and distribution settings. For a new app, create it outside any unrelated `moon.work`. With the Proton CLI installed, choose one command:

```sh
proton_cli new my-app                     # Rabbita frontend and native backend
proton_cli new my-app --template minimal  # Single native module with inline HTML
```

Without the CLI, scaffold directly:

```sh
moonx moonbit-community/moon-new my-app \
  --template moonbit-community/proton --branch main --subdir templates/minimal
```

Use `templates/isomorphic` for the Rabbita app. Read the generated module's `moon.mod` (under `backend/` in the isomorphic template) for its Proton version. Install `moonbit-community/proton_cli@<version>` with `moon install`, keeping all Proton dependencies on that release. Use a MoonBit toolchain compatible with that release. The isomorphic frontend also needs Node.js, npm and the Warren version in the generated README.

One tested combination for the minimal template is Proton 0.10.1 with MoonBit 0.10.22 (2026-11-19). If the template still pins 0.9.1 and its CLI fails to compile at `read_into`, run these commands from the generated app with that toolchain:

```sh
moon add --upgrade moonbit-community/proton@0.10.1
moon install moonbit-community/proton_cli@0.10.1
```

## Change the application

In a minimal app, edit `app/main.mbt`. The native entry point loads the project configuration and starts Proton's event loop:

```moonbit
///|
async fn main {
  @proton.html("Hello", "<h1>Hello from MoonBit</h1>")
  ..config(@proton.load_config())
  .run_or_abort()
}
```

Use `..` for configuration methods that mutate the app and return `Unit`. Use `.` for the final run call. For a built frontend, point `@proton.asset` at the generated HTML entry, as in the isomorphic template. Set the application's stable reverse-DNS `identifier` in `proton.project.json`.

For an isomorphic feature that crosses the frontend/backend boundary:

1. Define the typed command descriptor and its request and reply in `shared/`. Both targets import the same descriptor.
2. Bind its native handler with `registrar.bind` in `backend/`. Follow the existing `..commands(...)` registration in `backend/app/main.mbt`.
3. Invoke the descriptor from the Rabbita frontend with `@proton_rabbita.invoke`. When a write must refresh other windows, follow the scaffold's typed change event. Attach each destination in `setup_window` and detach it through `context.add_cleanup`. [Todo walkthrough](https://moonbit-community.github.io/proton/tutorial/isomorphic.html)

For OS operations such as reading a file, add the matching `proton_ext` package on the native side. Grant the required operations and resource scope through the app's `..capability(...)` before invoking them from the frontend. [Capability example](https://moonbit-community.github.io/proton/tutorial/capabilities.html)

## Run and package

Run commands from the directory containing `proton.project.json`. Use `proton_cli dev` to exercise the desktop app. It starts the configured frontend server and prepares the release-matched runtime and subprocess on first use. Use `proton_cli setup` to prewarm these dependencies before a direct Moon build, and `proton_cli doctor` to diagnose setup issues.

Check the minimal template with `moon check --target native`, or the isomorphic workspace with `moon check --target js,native`. For an isomorphic command change, run the generated backend and frontend tests and exercise the operation in the app.

To distribute on the current host, stop the dev app and run:

```sh
proton_cli package --release --dry-run
proton_cli package --release
```

Inspect the resolved format and output path in the plan. Open the resulting artifact to check that its frontend loads with the dev server stopped. See the [packaging reference](https://moonbit-community.github.io/proton/command-line-interface/packaging.html) for platform prerequisites, icons and signing.
