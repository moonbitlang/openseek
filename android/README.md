# SeekMoon for Android

Kotlin hosts the shared MoonBit/Rabbita frontend in a Jetpack Compose + Material
3 shell. Connect conversations and commands run on the selected computer.
Cloud conversations work without a connected device.

## Build

Requires Node, MoonBit, JDK 17+, Android SDK platform 36 and build tools.
Set `ANDROID_HOME` and `JAVA_HOME` for your installation, then run:

```sh
node android/build.mjs
adb install -r android/app/build/outputs/apk/debug/app-debug.apk
adb shell am start -n com.moonbit.openseek.connect.debug/com.moonbit.openseek.MainActivity
```

This builds the shared frontend from the checkout and packages it in a
debug-signed Android 8+ APK. The debug app has a separate application ID and
can coexist with the release.

On pull requests, Android CI runs the same build, lint and native tests and
uploads the debug APK. It also runs R8 without signing to catch missing
classes and invalid rules before release.

## Release and homepage downloads

The `Desktop release` workflow builds Android on `main` alongside macOS,
Windows and Browser. The Android job packages the same release's Browser
archive into the APK with `--browser-bundle`, stamps the version, and hands
`MoonBit365-android.apk` to the publisher for upload to OSS and S3. The
publisher verifies size and SHA-256 before adding `platforms.android` to the
API-owned release manifest. The homepage reads that manifest; the Android
download card appears once a release includes the APK.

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

Output: `desktop/dist/MoonBit365-android.apk`. The APK's version defaults to
`desktop/moon.mod`; `-PreleaseVersion=X.Y.Z` overrides it for a direct Gradle
build. Versions follow the release workflow's `major.minor.patch` range
(major <= 9999, minor/patch <= 99), with a monotonic Android `versionCode` of
`major * 10000 + minor * 100 + patch + 1`.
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

## Use

On a signed-out launch the app presents a native welcome screen with
**Continue with email** and **Continue with GitHub**; login opens the
system browser's Auth Tab (or Custom Tab fallback) and returns to the app.
While the console loads, a native launch screen stays visible until the page
renders, with Retry and Open Cloud recovery on slow or failed loads. The last
visited Cloud or device path is restored across restarts, falling back to Cloud
if a saved route is no longer available.

Tap the top-left menu button on a Cloud chat to open the native sidebar drawer
with recent-chat search, New chat, Import conversation, Workspaces, Skills,
Scheduled and account settings. The top-right menu offers conversation
actions such as Export or opening the file panel. Choose **Workspaces** (or tap
the menu button inside a remote chat) for the full-screen remote workspace
browser with device filters, online/offline and protocol-compatibility status,
expandable project threads, new-chat shortcuts and pull-to-refresh. Compose
renders Settings navigation, Devices and MCP. General, Appearance and other
hosted settings share the responsive Web forms with Desktop. These forms and
Skills sit beneath a native top bar.

Back dismisses a native drawer or full-screen native panel first. In a hosted
Settings or Skills page, `openseek-back` lets the Web menu close before the
native toolbar navigates away. A menu keeps the page's toolbar and inset;
a modal dialog takes over the screen. When no layer handles Back, the app
navigates WebView history or moves the task to the background.

## Authentication and assets

Debug and release builds always serve the frontend from the installed APK.
The WebView loads the bundled `index.html` for Cloud and device pages and
uses `WebViewAssetLoader` for `/console/android/` and `/assets/` on
`https://moonbit365.com`. Browser releases and rollbacks do not change the
installed frontend. To update it, install a new APK.

After an upgrade from an APK with independent Browser updates, Android
cancels any pending Browser download and removes the `frontend_update`
preferences and both app-specific `files/frontend/` directories. Cleanup
runs in the background and retries on a later launch if storage is
unavailable. It preserves WebView data, the last visited route and APK updates.

Connect HTTP/WebSocket routes use that origin and the shared v2 account token;
WebSocket connections use single-use Connect tickets. Browser login uses the
existing `/v2/auth/account/start` and account exchange with S256 PKCE. Instead
of a loopback port it passes the application ID as `scheme`, so the browser
returns the state-checked code to `<application id>://oauth/complete`: Android
freezes the app's process while the user is away from it, and a frozen process
cannot answer a loopback redirect. The code is useless without the app's
verifier, and the account token never enters a URL. Android transfers the
exchanged session into the WebView's existing account store and reloads the
current document. An interrupted process requires a fresh login attempt.
WebView cookies and browser cookies stay separate.

Native ownership checks use the HTTPS origin, not an application route. The
`/console/android/` mount identifies APK assets only; it does not determine
whether login, Back or file selection is available. CSR route parsing and history
belong to the frontend. Cleartext, mixed content and file URL access are disabled.
Inspection is debug-only.

## Mobile shell compatibility

Android and its bundled frontend use only `SeekMoonMobileShell/2`. The
[bridge](app/src/main/java/com/moonbit/openseek/ConsoleBridge.kt) registers
at document start on the trusted console origin. Each document negotiates
capabilities before the frontend mounts. The `appearance` domain supplies the
theme preference and canvas RGB channels to Compose. Android does not inject
CSS; the bundled frontend owns all Web styling.

With the bridge installed, Android keeps the launch screen until it verifies
the document's handshake. If the document negotiates `page`, Android waits for
page state before revealing the UI. Otherwise the Web UI handles loading,
sign-in and recovery. A stalled handshake or main-frame load error still
offers Retry and Open Cloud.

The shared frontend owns the Web editor, streaming, approvals, stop,
conversation history and WebSocket reconnection. Android owns keyboard and
system-bar insets, theme-synced system bars, file selection, downloads, Back
and WebView lifecycle. Notifications and background services are not guaranteed.

WebView cannot fetch a `blob:` download and drops the anchor's `download`
name. A document-start script on the application origin remembers each blob
anchor the page activates and reads it before the page revokes its URL; the
shell then offers Android's save dialog (`BlobDownloads.kt`).

The launcher icon uses the white rabbit paths from
`desktop/package/macos/appicon.svg` and the blue background (`#3B6EF5`) from
Desktop's packaged `AppIcon.icns` / `appicon.png`. Android applies its own
adaptive icon mask; Android 13+ also has a monochrome layer for themed icons.

## Validation

The [browser tests](../desktop/e2e/README.md) exercise the shared frontend.
The installed APK additionally supplies Compose controls and the WebView
message channels. After building the APK:

```sh
./android/gradlew -p android testDebugUnitTest lintDebug
```

The native tests cover the start URL's scheme and PKCE challenge, and the
return URL's state check, denial and rejection of other returns. The code is
redeemed only after the browser has returned to the app, since Android 15 and
later fail a backgrounded app's network requests.
Origin tests cover arbitrary frontend paths and reject other origins.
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

### In-place upgrade from the Browser updater

Install a `v0.2.79` debug APK built with `-PfrontendUpdates -PreleaseVersion=0.2.79`
on a test emulator. Before launch, use `adb shell run-as com.moonbit.openseek.connect.debug`
to stage a compatible Browser bundle under `files/frontend/0.2.79/releases/test/`
and write `test` without a newline to `files/frontend/0.2.79/next`. Open a
test chat and verify the WebView serves the staged `assets/frontend.js`
by checking its distinct SHA-256 digest. To check download isolation,
queue a Browser archive and an APK and record their download IDs.

Build the current debug APK with the same key and a higher `-PreleaseVersion`.
Install it with `adb install -r` and launch it offline. Before running the
drawer smoke, check the restored route, WebView account storage and cookies.
Verify that the old files and Browser download are gone while the pending APK
update survives. Repeat after a cold start and run the drawer smoke with
`SHELL_WEB_SHA256` set to the new APK's script digest.
