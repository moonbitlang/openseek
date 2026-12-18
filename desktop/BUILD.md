# Desktop build

Run commands from the repository root. [desktop/package/build.mjs](package/build.mjs)
is the build entry point. The `moon run ./desktop/package/<platform>` wrappers
forward arguments to it. Moon compiles the app, engine, and frontend; Proton
packages the native app and handles signing and notarization.

Use Node.js 22, `moon`, `moonx`, `curl`, `tar`, and a native compiler for the
target platform. The build needs no npm install. Allow network access for
Proton's CEF setup and the verified build inputs.

## Development

```sh
just desktop-package                       # Current platform, packaged .dev app
node desktop/package/build.mjs browser     # Debug browser console
just desktop-build-scripts-check           # Build script and wrapper checks
```

Use the packaged app in `desktop/dist/` for development and host validation.
`just desktop-dev` runs Proton unbundled and does not verify installed lookup.

Debug packages use the `.dev` identity by default. To test an optimized build
alongside the shipped app, combine `--release` with `--dev-identity`. For
example, on macOS:

```sh
node desktop/package/build.mjs macos --release --dev-identity --no-open
open desktop/dist/MoonBit365Dev.app
```

## macOS distribution

Use a Developer ID Application identity and a notarytool keychain profile:

```sh
node desktop/package/build.mjs macos --release --no-open \
  --target dmg --target zip \
  --sign "Developer ID Application: Name (TEAMID)" \
  --notarize openseek
```

Signing requires a DMG or ZIP target. Notarization requires signing and a DMG.
On failure, check the build log for Apple's report matched to the DMG by
SHA-256. Failure to retrieve the report does not replace the packaging error.

Keep the engine and host deployment targets aligned. The engine uses a
separate build cache to avoid reusing objects built for a newer macOS.
Only the development identity enables debugger attachment. Rebuild and
relaunch after changing entitlements, then use `xcrun lldb -p <PID>`.

## Windows distribution

Run in an MSVC environment with `CL=/bigobj`. The installer also requires
NSIS (`makensis.exe` on `PATH`).

```sh
node desktop/package/build.mjs windows --release --target installer
node desktop/package/build.mjs windows --release --target zip
```

Only the staged engine copy switches to the GUI subsystem. Test the installed
app and portable ZIP independently, including child processes without a console.

## Linux distribution

```sh
node desktop/package/build.mjs linux --release
```

The build runs `appimagetool` in extract-and-run mode. A successful build
does not establish that the AppImage can mount or find its runtime libraries
on the target system.

## Browser release

```sh
node desktop/package/build.mjs browser --release
```

For a versioned Cloud archive, set `SEEKMOON_BROWSER_RELEASE` to the published
version when building. This generates `cloud.html` for hosted Cloud routes.
The CDN and application-origin fallback must serve assets from the same release.

Build and test native distributions on their target operating systems. See
[package verification](package/README.md) for staged inputs and installed
artifact checks, including signatures and the notarization ticket.
