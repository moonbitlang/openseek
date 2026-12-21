# MoonBit 365 for Android

Jetpack Compose + Material 3 shell hosting the bundled MoonBit frontend over `SeekMoonMobileShell/2`.
See [Mobile App Design & Style Constraints](../docs/design/mobile-app.md) for UI/style rules and [Mobile Shell V2](../desktop/frontend/mobile_shell/README.md) for protocol contracts.

## Build & Install

Requires Node.js, MoonBit, JDK 17+, and Android SDK platform 36 (`ANDROID_HOME` and `JAVA_HOME` configured).

```sh
node android/build.mjs
adb install -r android/app/build/outputs/apk/debug/app-debug.apk
adb shell am start -n com.moonbit.openseek.connect.debug/com.moonbit.openseek.MainActivity
```

Debug builds use `.debug` application ID (coexists with release) and disable self-update checks.

## Release Build

Set signing environment variables (`OPENSEEK_ANDROID_KEYSTORE_PATH`, `OPENSEEK_ANDROID_KEY_ALIAS`, `OPENSEEK_ANDROID_KEYSTORE_PASSWORD`, `OPENSEEK_ANDROID_KEY_PASSWORD`) and run:

```sh
node android/build.mjs --release
```

- Output: `desktop/dist/MoonBit365-android.apk` (version defaults to `desktop/moon.mod`, override with `-PreleaseVersion=X.Y.Z`; `versionCode = major * 10000 + minor * 100 + patch + 1`).
- CI (`Desktop release` workflow) reads `ANDROID_KEYSTORE_{BASE64,PASSWORD,ALIAS}` and `ANDROID_KEY_PASSWORD` secrets and archives `android/app/build/outputs/mapping/release/mapping.txt` for `retrace`. Always preserve the same release keystore for in-place updates.
- Release builds check `https://moonbit365.com/desktop/releases/latest.json` at most every 6 hours and install verified updates via `DownloadManager` + `PackageInstaller`.

## Validation

```sh
./android/gradlew -p android testDebugUnitTest lintDebug
```

Emulator smoke tests (requires `desktop/e2e` deps and debug APK installed on an English-locale emulator):

```sh
ANDROID_SERIAL=emulator-5580 node android/smoke.mjs
ANDROID_SERIAL=emulator-5580 node android/mobile_drawer_smoke.mjs
```

Set `SHELL_WEB_SHA256` to the SHA-256 of `desktop/dist/browser/assets/frontend.js` to verify the bundled script served by the APK.
