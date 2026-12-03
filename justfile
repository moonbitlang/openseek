# Use Windows PowerShell without requiring Git Bash or WSL.
set windows-shell := ["powershell.exe", "-NoLogo", "-NoProfile", "-Command"]

CRAM_SHELL := if os() == "windows" { env_var("ProgramFiles") / "Git/bin/bash.exe" } else { "bash" }

default:
    just --list

# Check the two production targets together and verify repository formatting.
check:
    just check-workflows
    just check-prompt
    moon check --target native --deny-warn
    moon check --target js --deny-warn
    moon fmt --check

# Check standalone bundled scripts against their declared dependencies without running them.
check-workflows:
    moon run scripts/check-workflows.mbtx

# Build every root workspace member for the production targets.
build:
    moon build --target native
    moon build --target js

# The runtime lives outside the repository in ~/.proton/store, keyed by the CEF
# archive digest and layout version pinned in the Proton release, so every
# Proton upgrade that moves either key is a cache miss. The resulting failure
# reads as a missing cef_browser_capi.h rather than a missing runtime.
# Install the CEF runtime Desktop's Proton dependency compiles against.
cef-setup:
    moonx moonbit-community/proton_cefsetup

# Serve recorded sessions in the browser; flags pass through to the server
# (e.g. just inspect --session-root path/to/sessions --port 8081).
inspect *args:
    moon build cmd/viz_app --target js
    moon run inspect -- {{ args }}

# Build this checkout's wasm UI and engine, then run the UI under moonrun
# with --engine pointing at the wasm engine. Wasm incremental rebuilds skip
# the native link. Flags pass through to the UI
# (e.g. just tui --continue, just tui -C ../other-project). It runs in the
# invoking directory, so a relative -C resolves against it like any other
# command's, with absolute paths to this checkout. The `--` before the UI
# flags belongs to moonrun.
[no-cd]
tui *args:
    moon -C {{ justfile_directory() }} build . openseek_tui --target wasm
    moonrun {{ justfile_directory() }}/_build/wasm/debug/build/moonbitlang/openseek_tui/openseek_tui.wasm -- --engine {{ justfile_directory() }}/_build/wasm/debug/build/moonbitlang/openseek/openseek.wasm {{ args }}

# Run workspace MoonBit tests plus the offline OpenSeek CLI documentation tests.
test: test-moon test-cram test-app-server test-turn-finish test-subagents test-workflows

# Run the offline CLI documentation tests (Git Bash on Windows).
test-cram:
    moon cram test tests/cram --shell '{{ CRAM_SHELL }}'
    moon cram test openseek_tui/tests/cram --shell '{{ CRAM_SHELL }}'

# Verify direct service startup and sibling engine resolution after changing workspace.
test-app-server:
    moon build desktop/backend/server --target native
    moon run tests/integration/app_server.mbtx _build/native/debug/build/openseek_desktop/backend/server/server.exe

# Real CLI lifecycle regression with an offline scripted model.
test-turn-finish:
    moon build . --target native
    moon run tests/integration/turn_finish.mbtx _build/native/debug/build/moonbitlang/openseek/openseek.exe

# Real CLI subagents (parent and real children) with an offline scripted model.
test-subagents:
    moon build . --target native
    moon run tests/integration/subagents.mbtx _build/native/debug/build/moonbitlang/openseek/openseek.exe
    moon run tests/integration/review_workflow.mbtx _build/native/debug/build/moonbitlang/openseek/openseek.exe
    moon run tests/integration/subagent_send.mbtx _build/native/debug/build/moonbitlang/openseek/openseek.exe
    moon run tests/integration/workers.mbtx _build/native/debug/build/moonbitlang/openseek/openseek.exe
    moon run tests/integration/approval_review.mbtx _build/native/debug/build/moonbitlang/openseek/openseek.exe
    moon run tests/integration/directory_workers.mbtx _build/native/debug/build/moonbitlang/openseek/openseek.exe
    moon run tests/integration/directory_recovery.mbtx _build/native/debug/build/moonbitlang/openseek/openseek.exe

test-moon:
    moon test --target native
    moon test --target js

# Refresh generated prompt sources from Markdown.
prompt:
    moon run scripts/md_to_mbt_string -- prompt/default_prompt.mbt.md prompt/generated_default_prompt.mbt
    moon run scripts/md_to_mbt_string -- prompt/moonbit_syntax_and_api.mbt.md prompt/generated_moonbit_syntax_and_api.mbt
    moon run scripts/md_to_mbt_string -- prompt/slash/ultrareview_prompt.mbt.md prompt/slash/generated_ultrareview_prompt.mbt
    moon run scripts/md_to_mbt_string -- prompt/slash/simplify_prompt.mbt.md prompt/slash/generated_simplify_prompt.mbt
    moon run scripts/md_to_mbt_string -- prompt/slash/shrink_prompt.mbt.md prompt/slash/generated_shrink_prompt.mbt
    moon run scripts/md_to_mbt_string -- prompt/slash/dream_prompt.mbt.md prompt/slash/generated_dream_prompt.mbt

check-prompt:
    moon run scripts/md_to_mbt_string -- --check prompt/default_prompt.mbt.md prompt/generated_default_prompt.mbt
    moon run scripts/md_to_mbt_string -- --check prompt/moonbit_syntax_and_api.mbt.md prompt/generated_moonbit_syntax_and_api.mbt
    moon run scripts/md_to_mbt_string -- --check prompt/slash/ultrareview_prompt.mbt.md prompt/slash/generated_ultrareview_prompt.mbt
    moon run scripts/md_to_mbt_string -- --check prompt/slash/simplify_prompt.mbt.md prompt/slash/generated_simplify_prompt.mbt
    moon run scripts/md_to_mbt_string -- --check prompt/slash/shrink_prompt.mbt.md prompt/slash/generated_shrink_prompt.mbt
    moon run scripts/md_to_mbt_string -- --check prompt/slash/dream_prompt.mbt.md prompt/slash/generated_dream_prompt.mbt

# Import the latest markdown build (or a specified commit) and regenerate the prompt.
update-docs commit="latest":
    moon run scripts/update-moonbit-docs.mbtx {{quote(commit)}}

# Build the editor's web distribution and reference server in its scoped workspace.
editor-build:
    just --justfile editor/justfile build

# Run the editor's MoonBit tests on every target supported by its scoped workspace.
editor-test:
    just --justfile editor/justfile test

# Run the editor's required Playwright smoke and component suites.
editor-test-browser:
    just --justfile editor/justfile test-browser-smoke

# Run Desktop's Rabbita views in Chromium through the browser-console bundle.
desktop-test-browser:
    just --justfile desktop/justfile test-browser

# Build the frontend and exercise file artifact previews with fixture transport.
desktop-test-artifacts:
    node desktop/e2e/run-artifact-offline.mjs

# Check the Proton window host, which builds in its own desktop/app/moon.work.
desktop-app-check:
    just --justfile desktop/justfile app-check

# Run the Proton window host's tests in its own workspace.
desktop-app-test:
    just --justfile desktop/justfile app-test

# Parse Desktop's checked-in build scripts.
desktop-build-scripts-check:
    just --justfile desktop/justfile build-scripts-check

# Build the current host's Desktop package.
desktop-package:
    just --justfile desktop/justfile package

# Build and launch the unbundled Desktop host.
desktop-dev:
    just --justfile desktop/justfile dev

# Run the session viewer's Rabbita views in Chromium.
viz-test-browser:
    just --justfile cmd/viz_app/justfile test-browser

# Exercise bundled agent workflows against an offline child contract.
test-workflows:
    moon run tests/integration/workflows
