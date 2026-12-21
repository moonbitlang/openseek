# MoonBit 365 for iOS

UIKit + SwiftUI shell hosting the bundled MoonBit frontend (`Console.webarchive`) over `SeekMoonMobileShell/2`.
See [Mobile App Design & Style Constraints](../docs/design/mobile-app.md) for UI/style rules and [Mobile Shell V2](../desktop/frontend/mobile_shell/README.md) for protocol contracts.

## Build & Run

Requires Node.js, MoonBit, and Xcode (iOS 17.4+ simulator or physical iPhone).

1. Open `ios/MoonBit365.xcodeproj` in Xcode.
2. Select scheme **MoonBit365** and an iPhone simulator (or your device with Signing & Capabilities configured), then press **⌘R**.

The Xcode build packages the browser frontend from the same checkout (or `SEEKMOON_BROWSER_DIR`) as `Console.webarchive`.

## TestFlight & CI

- Bundle ID: `com.moonbit.moonbit365` · Display name: **MoonBit 365** · Team ID: `NYZ3LQ5QWC`.
- Repository secrets for [iOS TestFlight](../.github/workflows/ios-testflight.yml): `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8`.
- Run [iOS Integration](../.github/workflows/ios-integration.yml) ahead of release; TestFlight reuses a passing integration run on the exact commit or runs the full simulator suite otherwise.

## Validation

Unit tests (macOS SwiftPM — keep host-independent logic in `ios/MoonBit365/Core/`):

```sh
swift test --package-path ios
```

Lint (run from `ios/` with SwiftLint 0.65.1):

```sh
swiftlint lint --strict
plutil -lint Info.plist ExportOptions.plist MoonBit365/PrivacyInfo.xcprivacy MoonBit365/*.lproj/*.strings
```

Full UIKit/WKWebView simulator tests (pick an available simulator from `xcrun simctl list devices available`):

```sh
xcodebuild -project ios/MoonBit365.xcodeproj -scheme MoonBit365 \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath ios/.artifacts/simulator -parallel-testing-enabled NO test
```

Use `-scheme LiveSmoke` for live sign-in and conversation smoke checks.
