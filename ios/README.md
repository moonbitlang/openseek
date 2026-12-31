# MoonBit 365 for iOS

UIKit + SwiftUI shell hosting the bundled MoonBit frontend over `SeekMoonMobileShell/2`.
See [Mobile App Design & Style Constraints](../docs/design/mobile-app.md) for UI/style rules and [Mobile Shell V2](../desktop/frontend/mobile_shell/README.md) for protocol contracts.

## Build & Run

Requires Node.js, MoonBit, and Xcode (iOS 17.4+ simulator or physical iPhone).

1. Open `ios/MoonBit365.xcodeproj` in Xcode.
2. Select scheme **MoonBit365** and an iPhone simulator (or your device with Signing & Capabilities configured), then press **⌘R**.

The Xcode build packages the browser frontend from the same checkout (or `SEEKMOON_BROWSER_DIR`) as `Console.webarchive.lzfse`.
The app decompresses it in memory off the main thread when WebKit needs a new document. It keeps no expanded copy on disk.

## TestFlight & CI

- Bundle ID: `com.moonbit.moonbit365` · Display name: **MoonBit 365** · Team ID: `NYZ3LQ5QWC`.
- Repository secrets for [iOS TestFlight](../.github/workflows/ios-testflight.yml): `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`.
- [iOS pull requests](../.github/workflows/ios.yml) and **iOS TestFlight** share [SwiftLint, resource validation, and Swift unit tests](../.github/actions/check-ios/action.yml). The PR workflow also builds a simulator app.
- Run **iOS TestFlight** on the release commit to build the versioned browser bundle, archive the Release app, and verify its metadata and resources before signing and uploading.
- Uncheck **Upload to App Store Connect / TestFlight** to stop after verifying the archive. A local ad hoc signature carries the production APNs entitlement into export. Xcode applies the distribution signature during upload.

## Task notifications

Enable Push Notifications for `com.moonbit.moonbit365` and use a matching provisioning profile. The app and its entitlement both use `APS_ENVIRONMENT`. Debug uses `development` (sandbox) and TestFlight uses `production`. Override the build setting for a development-signed Release build. Verify the signed app's `aps-environment` against `APSEnvironment` in its Info.plist.

The [relay](https://github.com/moonbitlang/openseek-api/blob/main/docs/apns.md) needs the migration and signing key for the corresponding environment. Keep signing keys on the relay. The app sends the current APNs token using the signed-in session. It remembers the notification choice per account on this installation.

Check both environments on an iPhone.

1. Submit a task. Dismiss the first invitation and confirm later submissions leave the choice in **Settings → General → Task notifications**. Enable there, deny permission and tap the switch again to open iOS Settings. Allow alerts and return to the app. If registration fails, tap the same switch to retry.
2. Send a test notification. Check delivery separately from Apple's acceptance. Finish a Cloud or desktop task and trigger a desktop approval request. Only the foreground conversation already on screen should suppress its banner.
3. Tap an alert with the app in the background and again after a cold launch. Verify the correct conversation opens. Change language, disable notifications and check sign-out and account switching on the same phone.

## Validation

Unit tests (macOS SwiftPM — keep host-independent logic in `ios/MoonBit365/Core/`):

```sh
swift test --package-path ios
```

Lint (run from `ios/` with SwiftLint 0.65.1):

```sh
swiftlint lint --strict
plutil -lint Info.plist ExportOptions.plist MoonBit365.entitlements MoonBit365/PrivacyInfo.xcprivacy MoonBit365/*.lproj/*.strings
```

Run the full UIKit/WKWebView suite locally. CI does not run simulator tests. Pick an available simulator from `xcrun simctl list devices available`.

```sh
xcodebuild -project ios/MoonBit365.xcodeproj -scheme MoonBit365 \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath ios/.artifacts/simulator -parallel-testing-enabled NO test
```

Use `-scheme LiveSmoke` for live sign-in and conversation smoke checks.
