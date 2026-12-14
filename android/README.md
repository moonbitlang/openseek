# SeekMoon for Android

Remote conversations through Connect. Kotlin hosts the shared MoonBit/Rabbita
frontend; Connect conversations and commands run on the selected computer.
The shared Chat tab also provides Cloud conversations without a connected device.

## Build

Requires Node, MoonBit, JDK 17+, Android SDK platform 36 and build tools.
Set ANDROID_HOME and JAVA_HOME for your installation, then run:

```sh
node android/build.mjs
```

APK: `android/app/build/outputs/apk/debug/app-debug.apk`

```sh
adb install -r android/app/build/outputs/apk/debug/app-debug.apk
adb shell am start -n com.moonbit.openseek.connect.debug/com.moonbit.openseek.MainActivity
```

This builds a debug-signed Android 8+ APK. CI runs the same build, lint and
native tests on pull requests and uploads the debug APK as an Actions artifact.
The debug app has a separate application ID and can coexist with the release.
CI also runs the release shrinker without signing to catch missing classes
and invalid rules before publication.

## Release and homepage downloads

The existing `Desktop release` workflow builds Android on `main` alongside
macOS, Windows and Browser. It reuses that run's Browser archive, stamps the
same version into the APK, then uploads `MoonBit365-android.apk` to both OSS and
S3. The publisher verifies size and SHA-256 before adding `platforms.android`
to the API-owned release manifest. The homepage reads that manifest; the
Android download card appears once a release includes the APK.

Configure these repository Actions secrets before enabling the first release:

- `ANDROID_KEYSTORE_BASE64`: base64-encoded release keystore.
- `ANDROID_KEYSTORE_PASSWORD`: keystore password.
- `ANDROID_KEY_ALIAS`: signing key alias.
- `ANDROID_KEY_PASSWORD`: signing key password.

Keep a private backup of the keystore and passwords outside the repository.
All future updates must use the same signing key. Signing secrets are read only
by the main-only release build, never by pull-request checks. Missing secrets
fail the release before publication; the workflow never substitutes a debug key.
The temporary runner keystore is removed when the build step exits.

For a local signed build, export the matching environment variables, then run:

```sh
export OPENSEEK_ANDROID_KEYSTORE_PATH=/absolute/path/to/release.jks
export OPENSEEK_ANDROID_KEY_ALIAS=release
# Supply OPENSEEK_ANDROID_KEYSTORE_PASSWORD and OPENSEEK_ANDROID_KEY_PASSWORD
# privately in your environment; do not commit them or put them in commands.
node android/build.mjs --release
```

Output: `desktop/dist/MoonBit365-android.apk`. Without `--browser-bundle`, the
script builds the frontend from the checkout. CI passes
`--browser-bundle desktop/dist/SeekMoon.browser.tar.gz` from the same release.
The APK's version defaults to `desktop/moon.mod`; `-PreleaseVersion=X.Y.Z`
overrides it for a direct Gradle build. Versions follow the release workflow's
`major.minor.patch` range (major <= 9999, minor/patch <= 99), with a monotonic
Android `versionCode` of `major * 10000 + minor * 100 + patch + 1`.
Older releases predating Android remain valid rollback targets.

Release builds use R8 to optimize and obfuscate code and shrink Android
resources. The Desktop release workflow keeps each build's
`android/app/build/outputs/mapping/release/mapping.txt` as a separate
`MoonBit365-android-v<version>-mapping-<attempt>` Actions artifact. Save the
mapping for the published APK before the artifact expires. To decode a crash
with the Android SDK command-line tools, run `retrace mapping.txt trace.txt`
with that build's mapping.

## Self-update

Release builds update themselves from the same manifest as Desktop
(`https://moonbit365.com/desktop/releases/latest.json`). Each
time the app comes to the foreground, at most once every six hours, it
compares the manifest's `version` with its own `versionName`. When
`platforms.android` names a newer APK, a dialog offers to update. The system
`DownloadManager` then fetches the APK into the app's external files
directory, showing progress in the notification shade and retrying across
network loss and process death. When the download completes while the app is
in the foreground, or on the next return to it, the app checks the SHA-256
and starts the installation. If no newer release exists, or the release has
no APK, the app shows nothing, and manifest failures only reach the log; a
failed download shows a message.

Installing goes through `PackageInstaller`. The first time, Android asks the
user to allow installs from SeekMoon (`REQUEST_INSTALL_PACKAGES`); the app
then continues the installation when it returns from Settings. Android shows
its own confirmation unless the device is on Android 12+ and this app
installed the current version itself (`UPDATE_PACKAGES_WITHOUT_USER_ACTION`).
If Android destroys the app while the user is in Settings, the pending
installation is restored from the saved state. Installing stops the running
app, and Android does not reopen it. Android rejects an APK signed with a
different key, which is why every release must keep the same keystore.
Debug builds (`.debug`) never check for updates.

## Frontend updates

The app runs the same frontend as browsers without a new APK. Each time it
comes to the foreground, at most once every 30 minutes, it reads which Browser
release openseek-api serves at `/cloud`
(`https://moonbit365.com/browser/releases/current.json`). That may be
a Desktop release (`0.2.52`) or a console-only one (`browser-3.1`). These kinds
share no order, so the app follows whatever the server selects, rollbacks
included. When that release differs from the one the app runs, the system
`DownloadManager` fetches its archive
(`/desktop/releases/v<release>/SeekMoon.browser.tar.gz`) without a
notification and only on an unmetered, non-roaming network, resuming across
network loss and process death. Once it completes, a background job reads
the selection again. It discards a download the server has moved past.
Otherwise it copies the archive into app-private storage, verifies it against
the selection's `sha256` (other apps can modify the download manager's
external storage on Android 8–10), and extracts it, leaving out the `.br`/`.gz`
copies the server uses. A selection without a `sha256`, published before
openseek-api recorded it, is never downloaded. The app runs that release
from the next time it creates its WebView (normally the next launch), so a page
never mixes two releases' files. A release the server selects that matches the
APK's own version switches back to the bundled frontend without a download.

Each Browser bundle declares the oldest APK whose shell it works with in
`android.json`, copied from [`frontend.json`](frontend.json) by
`desktop/package/build.mjs browser`. Raise `min_android_version` to the release
that ships a shell change when the frontend starts to depend on that change.
The app adopts a release only when its own version is at least that minimum; it
remembers a refused release and does not download it again, and keeps its
current frontend until the APK itself updates. Bundles without `android.json`
predate frontend updates and are never adopted. A new APK starts from its own
bundle again and deletes the releases downloaded for the previous one. Failures
only reach the log.

Debug builds keep the frontend of their checkout. Pass `-PfrontendUpdates`
to Gradle to follow the published one, and `-PreleaseVersion=X.Y.Z` to meet
the bundle's minimum.

The launcher icon uses the white rabbit paths from
`desktop/package/macos/appicon.svg` and the blue background (`#3B6EF5`) from
Desktop's packaged `AppIcon.icns` / `appicon.png`. Android applies its own
adaptive icon mask; Android 13+ also has a monochrome layer for themed icons.

## Use

The app hosts the shared MoonBit/Rabbita browser frontend inside a Jetpack
Compose + Material 3 shell. On a signed-out launch it presents a native welcome
screen with **Continue with email** and **Continue with GitHub**; login opens
the system browser's Auth Tab (or Custom Tab fallback) and returns to the app.
While the console loads, a native launch screen stays visible until the page
renders, with Retry and Open Cloud recovery on slow or failed loads. The last
visited Cloud or device path is restored across restarts, falling back to Cloud
if a saved route is no longer available.

Tap the top-left menu button on a Cloud chat to open the native sidebar drawer
with recent-chat search, New chat, Import conversation, Workspaces, Skills,
Scheduled and account settings. Long-press the menu button for conversation
actions such as Export or opening the file panel. Choose **Workspaces** (or tap
the menu button inside a remote chat) for the full-screen remote workspace
browser with device filters, online/offline and protocol-compatibility status,
expandable project threads, new-chat shortcuts and pull-to-refresh. General,
Account and Devices settings render as native grouped Material 3 screens while
hosted editors (such as Engine or Archived chats) and Skills keep their web
content beneath a native top bar.

The shared frontend owns the Web editor, streaming, approvals, stop,
conversation history and WebSocket reconnection. The `appearance` domain of
`SeekMoonMobileShell/2` supplies the theme preference and canvas RGB channels
to Compose. The navigation channel supplies them for older Web bundles.
Android owns keyboard and system-bar insets, theme-synced system bars, file
selection, downloads, Back and WebView lifecycle. Notifications and background
services are not guaranteed.

## Authentication and assets

WebViewAssetLoader reserves `https://moonbit365.com/console/android/`
for the app's frontend: the downloaded Browser release once one is ready (see
Frontend updates), otherwise the APK bundle. The real Connect HTTP/WebSocket routes use that origin and
the shared v2 account token; WebSocket connections use single-use Connect tickets.
Browser login uses the existing `/v2/auth/account/start` and account exchange
with S256 PKCE. Instead of a loopback port it passes the application ID as
`scheme`, so the browser returns the state-checked code to
`<application id>://oauth/complete`: Android freezes the app's process while
the user is away from it, and a frozen process cannot answer a loopback
redirect. The code is useless without the app's verifier, and the account token
never enters a URL. Android transfers the exchanged session into the WebView's existing account
store and reloads the current document. An interrupted process requires a fresh login attempt. WebView cookies and browser cookies stay separate.

Native ownership checks use the HTTPS origin, not an application route. The
`/console/android/` mount identifies APK assets only; it does not determine
whether login, Back or file selection is available. CSR route parsing and history
belong to the frontend.

The Android shell adds `SeekMoonAndroid/<version>`, `SeekMoonNativeNav/1`
and `SeekMoonMobileShell/2` to the WebView user agent. It registers the
[shared bridge](app/src/main/java/com/moonbit/openseek/ConsoleBridge.kt)
at document start on the trusted console origin. Cleartext, mixed content
and file URL access are disabled. Inspection is debug-only.

## Mobile shell compatibility

Each document negotiates capabilities before the frontend mounts. The
[shared shell](../desktop/frontend/mobile_shell/transport.mbt) enables
the native drawer only when the host offers account, Cloud history, sidebar
and workspaces together. Opening a Cloud chat uses its account and session
IDs. Android retains the Web editor throughout.

| Android host | Behavior with the current Browser bundle |
| --- | --- |
| 0.2.51–0.2.52 | Bundled assets only. These tags predate the Browser updater. |
| 0.2.53–0.2.75 | Web sidebar and Web send preview. Hosts before 0.2.70 use the original console origin. |
| 0.2.76–0.2.77 | `openseekAndroidNav` reads Web navigation, history and workspaces. Its script handles the outgoing preview. |
| 0.2.78 | Same navigation bridge, with `openseekAndroidCloudHistoryV1` for [Cloud history](../desktop/frontend/native_cloud_history.mbt). |
| 0.2.79 | V2 drawer, transcript and presentations. The navigation bridge still relays appearance. |
| Hosts offering V2 `appearance` and all navigation capabilities | The navigation script skips its observers. Compose receives theme and canvas directly. |

The [Browser minimum](frontend.json) remains 0.2.51. The Web roster
(`data-remote-roster`), refresh button (`data-native-refresh-devices`) and
Android history V1 publisher can retire once every supported APK negotiates
the V2 drawer (first shipped in 0.2.79) and the upgrade path has been verified.
Every Android navigation host since 0.2.76 recognizes the refresh attribute.

The reverse direction has a separate lifetime. Keep the APK's history,
navigation and preview adapters while a rollback can select a pre-V2 Browser
bundle. Keep the appearance fallback until all selectable bundles publish
`appearance`. Before removal, open two same-title chats and refresh Workspaces
on the oldest supported host with the new bundle. Repeat on the new host
with the oldest rollback bundle, then return to the packaged bundle on a new
WebView. Verify the served script digest on every switch.

Back closes native overlays first (Settings picker/section, Skills bar, Remote
Workspaces, Sidebar drawer), then dispatches the frontend's cancelable
`openseek-back` event on the document so the frontend closes its topmost open
layer (a menu, dialog or panel), and finally navigates WebView history or moves
the task to the background.

## Validation

The [browser tests](../desktop/e2e/README.md) exercise the shared frontend,
including fallback behavior when a capability is missing. The installed APK
additionally supplies Compose controls and the WebView message channels.
It serves `/assets/` from the APK or the selected Browser release.

Both phone apps inject the [shared content styles](../desktop/styles/mobile_content.css)
before their platform overrides ([Android](app/src/main/res/raw/console_mobile.css),
[iOS](../ios/MoonBit365/ConsoleMobile.css)). These sheets ship with the apps,
not the selected Browser release, so they also apply after a Browser rollback.
Keep layouts specific to the current hosted markup in the Browser bundle.
Use the emulator checks below to exercise this boundary.

WebView cannot fetch a `blob:` download and drops the anchor's `download`
name. A document-start script on the application origin remembers each blob
anchor the page activates and reads it before the page revokes its URL; the
shell then offers Android's save dialog (`BlobDownloads.kt`).

After building the APK:

```sh
./android/gradlew -p android testDebugUnitTest lintDebug
```

The native tests cover the start URL's scheme and PKCE challenge, and the
return URL's state check, denial and rejection of other returns. The code is
redeemed only after the browser has returned to the app, since Android 15 and
later fail a backgrounded app's network requests.
Origin tests cover arbitrary frontend paths and reject other origins.
Frontend update tests cover the release pointer, the `android.json` minimum,
archive extraction (long paths, dropped copies, unsafe and truncated archives)
and switching releases only on the next WebView.
On a test emulator with the Connect debug APK running:

```sh
ANDROID_SERIAL=emulator-5580 node android/smoke.mjs
ANDROID_SERIAL=emulator-5580 node android/mobile_drawer_smoke.mjs
```

The Android smoke uses demo account/host responses, chooses the demo device
from the sidebar's device selector, verifies real keyboard insets, Back,
sending/stopping and that an export's Download opens Android's save dialog,
then reloads the real entry page. It preserves application data and credentials.
The drawer smoke uses the installed debug APK's WebView and taps Compose controls
to open same-title chats, import a repository or a JSON conversation, expand a
workspace, refresh an empty device list and switch the system bars between
light and dark appearance. Set `SHELL_WEB_SHA256` to the digest
of the expected `desktop/dist/browser/assets/frontend.js` to verify the served bundle.
These fixture checks do not establish an end-to-end run on your real computer;
that requires signing into GitHub and choosing your online device.
