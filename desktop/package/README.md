# Bundling command-line binaries

`package/build.mjs` acquires and stages the native tools shipped with
SeekMoon: the engine and the MoonBit seed. Text search needs no bundled
binary; it runs the `cli/rg` package through the seed's `moonx`.

Adding a binary is complete only when acquisition, package layout, runtime
lookup, child-process `PATH`, licensing, signing, and installed-artifact
validation all agree.

## Build input

Keep platform facts together in `Hosts`:

- exact upstream version and target name;
- archive type and executable suffix;
- SHA-256 for every downloaded third-party binary;
- supported operating system and architecture.

Download over HTTPS into `desktop/target/vendor-<tool>/cache/`. Recheck a
cached archive before reuse. On mismatch, delete it and fail or redownload; do
not stage unverified bytes. Extract into a target-specific work directory
after deleting its previous contents.

The MoonBit seed is selected by `desktop/.moonbit-version`. Packaging verifies
the extracted compiler with `moonc -v` and writes the seed stamp only after the
version matches.

## Package layout

Application-owned files live below Proton's resource directory:

```text
seekmoon/
  bin/
  licenses/
  skills/seekmoon/
  toolchains/
  web/
```

The shared frontend document lives at `web/index.html`; its resources live at
`web/assets/`. Browser archives use the identical layout, and every host
serves the document at its page routes with the resources at `/assets/`.
`index.html` and the lazy PDF, Mermaid and export loads name those resources
with root-absolute `/assets/` paths, so no host rewrites the document or
depends on a `<base>`. The relay serves one current Browser bundle; a host
built for another `HostProtocolRevision` is shown as unavailable instead of
being driven. The separate visualization app remains under `web/viz/` for the
host's own session sharing.
The web app manifest and its icons from `desktop/pwa/` ship in the same asset
directory; see `desktop/pwa/README.md`.

Add the executable and its licenses in `Build.stage`. Preserve platform
suffixes and executable permissions. If a macOS binary requires signing, also
it is covered by the `seekmoon/**` signing tree under
`platforms.macos.package.sign.binaries` in `proton.project.json`; Proton signs
every Mach-O in that tree, so a toolchain upgrade needs no list update.

If notarized packaging fails after creating a DMG, the build retrieves Apple
reports for this build's submissions and matches their SHA-256 to that DMG.
The matching reports, including their status and validation errors, appear in
the build log. A failed diagnostic lookup preserves the original build failure.

Do not resolve package files from the process working directory. Host features
append canonical paths to `@proton.resource_dir()`. Installed lookup must fail
closed rather than silently use a system copy.

## macOS debugger attachment

Development packages use `macos/MoonBit365Dev.entitlements`, which includes
`com.apple.security.get-task-allow` so LLDB can attach after launch with
`xcrun lldb -p <PID>`. Release packages (`--release`) use
`macos/MoonBit365.entitlements` without this permission. Rebuild and relaunch
MoonBit365Dev to apply entitlement changes; they do not change an already
running process. macOS must also authorize the debugger as a developer tool.

## Process environment

The intended `PATH` precedence is:

```text
bundled MoonBit bin : packaged command bin : login-shell PATH
```

Check the Desktop process, engine, Codex app-server, integrated terminals, and
children created with `inherit_env=false`. Login shells can replace `PATH`, so
terminal activation must restore the packaged directories afterward. On
Windows, avoid creating separate `Path` and `PATH` entries.

Development may use a documented system command because `package/dev` does
not stage the production resource tree. A successful development run is not
evidence that the installed lookup works.

## Validation

### Development checks

Follow the [Desktop validation rules](../AGENTS.md#validation-by-change-scope).
Commands below run from the repository root.

| Change | Targeted checks |
| --- | --- |
| Platform-specific build entry or resources | Affected script/package checks and a build on that platform. |
| Shared acquisition, staging, signing, or build logic | Matching tests listed in [desktop/justfile](../justfile); use `just desktop-build-scripts-check` when multiple entries are affected. Build affected platform variants. |
| Installed lookup or process environment | Relevant native package tests, such as `moon -C desktop/backend test host --target native`, and the affected behavior in an installed package. |

Expand to other platforms or root `just check`, `just test`, and `just build`
when shared contracts, dependencies, or build changes affect them, or when
explicitly required. Local packaging edits do not automatically require them.

### Complete release validation

For a complete release, build on every supported target operating system using
its corresponding command:

```sh
moon run ./desktop/package/macos -- --no-open
moon run ./desktop/package/linux
moon run ./desktop/package/windows
```

These commands download fixed Mermaid, xterm, and KaTeX distributions plus a
standalone esbuild executable, verify their checked-in SHA-256 digests, and
cache only the archives below `desktop/target/vendor-web/cache`. They do not
require npm.

Inspect the installed copy, not the extraction directory. During development,
select checks for the changed behavior; for complete release validation, apply
the platform-relevant checks to each installed artifact:

- run the packaged binary's harmless version probe;
- confirm licenses and executable permissions;
- inspect architecture and dynamic libraries;
- verify macOS deployment targets and strict signatures;
- test Windows portable ZIP and installer outputs;
- run the Linux AppImage with and without FUSE when supported;
- test on a machine without a system copy of the command;
- remove the packaged binary in a disposable package copy and confirm installed
  features report it missing.

## Shenzhen web publishing

After a desktop or console-only release, **Sync Shenzhen release** reads the
current public desktop manifest and browser selection from `moonbit365.com`.
It publishes the verified browser archive and the same installer metadata to
`moonbit365.cn`. The desktop installers continue to use the overseas account
and Cloud services. A manual run on `main` reconciles Shenzhen without
rebuilding installers or publishing another GitHub release.

Enable this workflow after the overseas browser bundle includes domestic
Cloud routing. Set the Actions secret `OPENSEEK_CN_DEPLOY_TOKEN` to a deploy
token accepted by the Shenzhen API. Configure its installer release base URL
or download redirect to serve the same public GitHub assets as the overseas
site. Both release APIs must be reachable from the publishing runner.
