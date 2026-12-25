# Desktop build

Run commands from the repository root. [desktop/package/build.mjs](package/build.mjs)
is the build entry point. The `moon run ./desktop/package/<platform>` wrappers
forward arguments to it. Moon compiles the app, engine, and frontend; Proton
packages the native app and handles signing and notarization.

Use Node.js 22, `moon`, `moonx`, `curl`, `tar`, and a native compiler for the
target platform (`wasm-opt` >= 116 from Binaryen is also required for
`browser --release` builds). The build needs no npm install. Allow network access for
Proton's CEF setup and the verified build inputs.

## Development

```sh
moonx cli/just desktop-package             # Current platform, packaged .dev app
node desktop/package/build.mjs browser     # Debug browser console
moonx cli/just desktop-build-scripts-check # Build script and wrapper checks
```

Use the packaged app in `desktop/dist/` for development and host validation.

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

## Regional desktop updates

Keep one installer per platform. These rules only route public updates.
Sign-in and Cloud traffic keep their existing origins.

### Before enabling the release workflow

1. Deploy the regional release endpoints on both API hosts. Copy the current
   and rollback versions of the five files in [upload-updates.sh](scripts/upload-updates.sh)
   from their original GitHub releases to the matching OSS keys. Preserve the
   original signed bytes. Set `OPENSEEK_UPDATES_REDIRECT_URL` on both hosts
   to `https://download.moonbitlang.cn/moonbitlang/openseek/releases/download`
   once the versioned edge route below works.
2. Keep the GitHub OIDC trust restricted to the release repository and main.
   Grant the role in `DESKTOP_DOWNLOAD_ROLE_ARN` `oss:PutObject` on those five
   names below `moonbitlang/openseek/releases/download/v*/` in `DESKTOP_OSS_BUCKET`.
   Allow `oss:ListParts` on the three large archives for checkpoint recovery.
   Grant `esa:PreloadCaches` and `esa:DescribePreloadTasks` on `ESA_SITE_ID`.
   Expire abandoned multipart uploads with a bucket lifecycle rule.
3. On the existing download host, add these dynamic **302** rules before the
   catch-all release redirect. Keep the trailing-slash rule disabled for this
   host. Exclude the three check paths from the catch-all. Keep the private OSS
   origin and immutable cache rule for versioned files only.

| Match on `http.host eq "download.moonbitlang.cn"` | Target expression |
| --- | --- |
| `ip.geoip.country ne "CN" and starts_with(http.request.uri.path, "/moonbitlang/openseek/releases/download/v")` | `concat("https://github.com", http.request.uri.path)` |
| Check path and `ip.geoip.country eq "CN"` | `concat("https://moonbit365.cn", http.request.uri.path)` |
| Check path and `ip.geoip.country ne "CN"` | `concat("https://moonbit365.com", http.request.uri.path)` |

Use this exact check path expression for both regions. Bypass caching for
these paths and their temporary redirects.

```text
http.request.uri.path in {"/desktop/releases/latest.json" "/desktop/releases/latest/windows-update.json" "/desktop/releases/latest/windows-update.json.sig"}
```

Before shipping, follow all three redirects from both regions. Compare the
manifest version with the regional release and both Windows files with the
signed assets at that tag. Check a full ZIP and EXE against their SHA-256
digests. Existing Windows installations still check GitHub until they take
an update. The signed installer URL in a new release already uses the mirror.

### Publishing and recovery

[Desktop release](../.github/workflows/desktop-release.yml) builds the packages,
publishes GitHub Latest and updates the overseas API and console. Its schedule
and version counter are independent of Shenzhen.

[Desktop release CN](../.github/workflows/desktop-release-cn.yml) runs separately
after a successful Desktop release on `main`. It restores the public GitHub
assets, verifies their digests and Windows signatures, and uploads the five
update files to OSS before switching the Shenzhen API and console. A failed
upload leaves the previous regional version live. ESA preload failures are
warnings because an uncached download can still reach OSS.

If the upload fails, rerun the failed CN job or sync the current public release
from `main` even after build artifacts expire:

```sh
gh workflow run desktop-release-cn.yml -R moonbitlang/openseek --ref main
```

The CN workflow has read-only GitHub access. It checks that GitHub Latest and
the overseas Desktop and Browser versions still agree before switching. If a
newer release has superseded the run, use the newer release. A separate Browser
release also changes the console version. Do not roll it back by replaying an
older Desktop release. For an intentional rollback select the same target on
both origins and keep the original signatures.
