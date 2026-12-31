# Packaging Desktop resources

[build.mjs](build.mjs) acquires build inputs and stages the application tree
for Proton. See [BUILD.md](../BUILD.md) for build and release commands.

## Acquire verified inputs

Keep platform and architecture mappings, archive formats, executable suffixes,
and version pins with the build's host definitions. For pinned native and web
vendor downloads, keep the expected SHA-256 in source, not beside the download.

- Download over HTTPS. Recheck cached archives before reuse. Delete a bad
  archive and stop rather than extracting unverified bytes.
- Cache archives under `desktop/target/`, not extracted or generated outputs.
  Recreate target-specific extraction directories to avoid stale files.
- Select the MoonBit seed from [`.moonbit-version`](../.moonbit-version).
  Verify the extracted compiler with `moonc -v` before writing its stamp.

Text search runs `cli/rg` through the seed's `moonx`; it does not require a
separate search executable.

## Stage one application tree

`Build.stage` owns `seekmoon/` below Proton's resource directory. Proton owns
its platform-specific parent. Resolve installed files from
`@proton.resource_dir()`, never from the working directory or a system copy.

- `bin/` holds the engine; `toolchains/` holds the platform MoonBit seed (and
  on Windows, a verified MinGit archive under `toolchains/git/windows-x64`
  carrying its upstream `LICENSE.txt`). Preserve executable permissions and
  platform suffixes. Stage licenses with each tool.
- `share/` supplies resources shared with the CLI and TUI. The host syncs it
  to `~/.openseek/share` under `~/.openseek/share.lock` and skips matching
  `.hash` values. The engine checks `OPENSEEK_RESOURCES_DIR` before that copy.
- `web/` supplies the same document and assets as the browser archive. Serve
  `/assets/` from the origin root, including lazy loads, without rewriting
  the document for nested routes. Keep the [push worker](../pwa/README.md)
  at `/sw.js`, not under `/assets/`.

Use the resolved Office Viewer package for both compilation and runtime
assets. Ship the fonts, PDF runtime, and required copyright, modification,
license, and source notices in both browser and native builds.

Proton signs every Mach-O under `seekmoon/**` on macOS, and signs
`seekmoon/bin/**` and `seekmoon/toolchains/moonbit/**` on Windows (leaving
upstream-signed MinGit binaries under `seekmoon/toolchains/git/**` untouched).
Keep new executables inside that signing tree. Remove stray `_build` output from
staged shared sources before signing, but retain the toolchain's own bundles.

## Preserve command lookup

Prepend the bundled MoonBit bin directory, then the packaged command bin,
to the login-shell `PATH`. On Windows, append the bundled MinGit `cmd/`
directory to `Path` as a fallback so an existing system Git installation keeps
precedence while hosts without Git can still fetch Mooncakes registry indices
and run Git commands. Restore that order after terminal shell startup.
Check the host, engine, integrated terminals, and children started with
`inherit_env=false`. On Windows, do not create competing `Path` and `PATH`
entries.

## Verify the installed artifact

Follow the [Desktop validation rules](../AGENTS.md). For shared staging changes,
run `moonx cli/just desktop-build-scripts-check` from the repository root and rebuild
on affected platforms. Inspect the installed copy, not the extraction tree.

1. Probe each changed binary's version, architecture, linked libraries,
   permissions, and licenses. Check that the staged assets load without a CDN.
2. Test without a system installation. Then remove the bundled tool from a
   disposable package copy and confirm the feature reports it missing rather
   than silently falling back to a system command.
3. On macOS, verify deployment targets, strict signatures, and the notarization
   ticket. On Windows, test the ZIP and installer. On Linux, exercise the
   AppImage with and without FUSE where supported.
