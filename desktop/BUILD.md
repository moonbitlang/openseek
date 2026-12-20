# Desktop build

The Desktop build has one sequential implementation:
`package/build.mjs`. It runs on Node 22 and uses only Node's standard library
plus the project tools already required by the build (`moon`, `moonx`, `curl`,
and `tar`).

| Owner | Responsibility |
| --- | --- |
| Moon | Compile the host, engine, and JavaScript frontends. |
| `package/build.mjs` | Download verified browser/native inputs, generate browser assets, and stage SeekMoon resources. |
| Proton | Run development CEF, create packages, sign, and notarize. |

The packages at `package/macos`, `package/windows`, `package/linux`,
`package/browser`, and `package/dev` preserve the existing `moon run`
commands. Each contains only a main function that forwards untouched arguments
through `package/internal/cli`; all parsing and build decisions live in
`package/build.mjs`. The entry packages belong to the `desktop` module and
support only the native target. They invoke backend and frontend builds through
the script, so `desktop` does not depend on either module.

## Commands

From the repository root:

```sh
# Current host's debug package
moonx cli/just desktop-package

# Development host
moonx cli/just desktop-dev

# Browser console
moon run ./desktop/package/browser

# Static checks for the build program and Moon entry packages
moonx cli/just desktop-build-scripts-check
```

The platform commands remain compatible:

```sh
# macOS; defaults to a debug app and opens it
moon run ./desktop/package/macos
moon run ./desktop/package/macos -- \
  --release --no-open --target dmg --target zip \
  --sign "Developer ID Application: Name (TEAMID)" \
  --notarize openseek

# Windows; defaults to ZIP and installer
moon run ./desktop/package/windows
moon run ./desktop/package/windows --target native -- --release --target installer

# Linux AppImage
moon run ./desktop/package/linux -- --release

# Browser release and development host
moon run ./desktop/package/browser -- --release
moon run ./desktop/package/dev
```

Windows installer builds require NSIS (`makensis.exe` on `PATH`). The release
workflow and the installer tests install NSIS 3.12.0 through Chocolatey.
On relevant pull requests, Windows CI tests the installer with a fixture
executable. On relevant pushes to `main` and manual runs, it builds the full
app, verifies that it opens a window, and uploads the unpacked app.
Both the app build and the release build set `CL=/bigobj` for MSVC.
The release workflow builds the installer and publishes
`MoonBit365-windows-x64-setup.exe`; `--target zip` remains available for local
portable builds.

Browser inputs and the standalone esbuild executable are fixed-version
upstream distributions with checked-in SHA-256 digests. Builds cache only
their downloaded archives; extraction and generated files are recreated on
every run. The same esbuild minifies the MoonBit-built `frontend.js` for a
release console bundle; a debug bundle copies the unminified output, and the
unminified MoonBit output is always in
`_build/js/<profile>/build/openseek_desktop/frontend/frontend.js`.

`--notarize` requires `--sign` and `--target dmg`. `--sign` requires a
distribution target (`dmg` or `zip`). A failed SHA-256 check deletes the
invalid archive and stops immediately.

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

### Recovery

The publish job stages all five files from the verified draft before making
it current. A failed transfer resumes within the job. On failure, rerun the
publish job for the same commit. A new runner starts with fresh checkpoints.
A failed ESA preload is reported separately and leaves OSS available on a
cache miss. For a rollback, select the same target on both release origins.
Keep the original signatures, including older manifests with GitHub URLs.

## Cloud browser releases

Versioned Browser archives include a dedicated `cloud.html` for the hosted
`/cloud` routes. On `moonbit365.com` it preloads the release's
stylesheets, supporting scripts and frontend module from ESA. For each file,
a failed preload or a four-second delay starts a request to the same release
on the application origin. The other hosts load their local release assets.
Older archives continue
to use their packaged `index.html`.

After a Browser or Desktop publish, the **Warm the published Cloud frontend**
workflow reads the active browser version and submits its Brotli asset to ESA.
Its run summary records the ESA task ID. To retry the current release, run
that workflow manually on main. Configure these GitHub repository variables
to enable it:

- `ESA_SITE_ID` for the ESA site containing `seekmoon-assets.moonbitlang.cn`
- `ALIYUN_OIDC_PROVIDER_ARN` for the GitHub Actions OIDC provider
- `ESA_PRELOAD_ROLE_ARN` for a role granting `esa:PreloadCaches` on that
  site, with trust scoped to this repository's main branch

## Execution order

Package commands perform these steps:

1. compile the frontend, prepare the browser assets, and compile viz;
2. set up the Proton CEF runtime;
3. compile the engine (on Linux, compile the window host first);
4. MoonBit seed download and `moonc -v` verification;
5. staging of the fixed `seekmoon/` tree;
6. one `proton_cli package` invocation for the requested formats.

`package/dev` builds the frontend, viz, and engine, then calls
`proton_cli dev --no-frontend`. Proton supplies the CEF environment and
runs the Desktop package; there is no second development launcher.

## Resource tree

All installed platforms receive the same application-owned tree:

```text
seekmoon/
  web/
    index.html
    assets/
      frontend.js
      app.css
      viewer.css
      codicon.ttf
      xterm.js
      xterm.css
      relative-time.js
      fonts/
      vendor/pdfjs/
      pdf-runtime.js
      mermaid/
      manifest.json, icon-*.png, apple-touch-icon.png
    viz/
  bin/
    openseek[.exe]
  share/
    .hash
    artifact/
    doc/
    licenses/OpenSeek-LICENSE
    workflow/
  skills/
  toolchains/moonbit/<platform>/
```

On startup, the packaged desktop host syncs `seekmoon/share/` into `~/.openseek/share`
(shared with the CLI and TUI, serialized via `~/.openseek/share.lock`, and skipped when
`~/.openseek/share/.hash` already matches `seekmoon/share/.hash`). The engine resolves
bundled resources in order: `OPENSEEK_RESOURCES_DIR` → `~/.openseek/share`.

`proton.project.json` includes `seekmoon/**`. Runtime code starts at
`@proton.resource_dir()` and appends paths below this tree. The platform outer
directories remain Proton details:

- macOS: `MoonBit365.app/Contents/Resources/seekmoon/`
- Linux: `usr/Resources/seekmoon/`
- Windows: `Resources/seekmoon/`

On macOS, the engine uses `target/moonbuild/macos-12.0` to isolate its
build cache. Proton builds the window host in `app/moon.work` when it packages
the app. Both builds receive `MACOSX_DEPLOYMENT_TARGET=12.0`.
On Windows, only the staged engine copy has its PE subsystem changed to GUI.

Downloaded archives stay under `desktop/target/`. Generated browser assets are
written below `desktop/target/web/`; source entrypoints live under
`desktop/frontend/build/`.

## Validation limits

The shared JavaScript parses on every host, but final native packages must
still be tested on their target operating systems. In particular, validate
AppImage dependencies on Linux, the portable ZIP and installer on Windows, and
the actual signatures and notarization ticket on macOS.
