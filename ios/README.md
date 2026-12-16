# MoonBit 365 for iPhone

Install the repository’s Node.js and MoonBit build tools, then open `ios/MoonBit365.xcodeproj` in Xcode, select **MoonBit365** and an iPhone simulator (iOS 17.4 or newer), then press **⌘R**. No developer account is needed for the simulator. To run on your iPhone, select it as the destination and choose your development team in Signing & Capabilities.

## TestFlight

The app uses bundle identifier `com.moonbit.moonbit365`, display name **MoonBit 365**, and Apple Team ID `NYZ3LQ5QWC`.

Before the first TestFlight upload:

1. Register the explicit App ID `com.moonbit.moonbit365` in the Apple Developer Portal.
2. Create the iOS app **MoonBit 365** bound to `com.moonbit.moonbit365` in App Store Connect.
3. For GitHub Actions uploads, create an App Store Connect API Key (**Users and Access → Integrations → App Store Connect API**, role `App Manager` or `Admin` with Cloud Managed Distribution signing access) and save these repository secrets:
   - `ASC_KEY_ID`
   - `ASC_ISSUER_ID`
   - `ASC_KEY_P8` (raw `.p8` PEM text or base64-encoded `.p8`)

To upload from GitHub Actions, trigger **Actions → iOS TestFlight** (`workflow_dispatch`). Leave `version` empty to use `MARKETING_VERSION` from the Release build settings, and `build_number` defaults to `github.run_number`. Uncheck `upload` to exercise the same test selection and verify the unsigned Release archive without contacting App Store Connect.

To run the full simulator suite ahead of a release, start [iOS Integration](../.github/workflows/ios-integration.yml) on the candidate branch or tag. This manual workflow runs without distribution credentials. After it passes, dispatch [iOS TestFlight](../.github/workflows/ios-testflight.yml) on the same commit.

- If the latest iOS Integration run for that exact commit passed, TestFlight runs the Swift unit tests on macOS and four simulator smoke tests covering signed-out startup, browser resources, composer input and native import, and distribution metadata.
- If the commit changed, the latest run is unfinished or unsuccessful, or GitHub cannot confirm the result, TestFlight runs the full simulator suite, including the unit tests.

Both paths build a fresh browser bundle with the requested version and build number and use it for testing and archiving. The run summary records the selected path and links to any reused result. The ordinary iOS PR check does not start either workflow.

To upload manually from Xcode, select **Any iOS Device (arm64)**, run **Product → Archive**, and choose **Distribute App → App Store Connect**.

The Xcode build packages the shared Browser release as `Console.webarchive`. A persistent WKWebView loads its HTML, scripts, styles and other assets locally at the original HTTPS Cloud or device URL. Cloud chats need no computer; for Connect, turn on Remote access in the desktop app, sign in with the same account and open **Navigation → Workspaces** and choose the project. The shared MoonBit/Rabbita page owns conversation history, streaming, approvals, stop and reconnection. The iPhone does not run an agent. Sign-in, sending messages and fetching new history require internet access. Previously opened Cloud conversations can be read offline. If a conversation has no cached history, the chat keeps its navigation menu and offers Retry for that conversation. Signing out clears the account’s cached history. While a saved workspace opens, a native loading screen stays visible until the console renders. A slow or failed load offers Retry and Open Cloud.

Find exported conversations and downloaded workspace files in **Files → Browse → On My iPhone → MoonBit 365**. Downloading the same filename again keeps both copies.

The shell appends `SeekMoonIOS/0.1.0` to the WebView user agent. The frontend ships from the same checkout as the shell. The shell hides the client-install promotion on iPhone. Swipe right from the left edge to open the native sidebar, which occupies 77% of the screen up to a maximum of 360 points. On a Cloud chat the top-left menu opens this sidebar too. Tap the magnifying glass to search recent Cloud conversations. Long titles end in an ellipsis. New Chat stays at the bottom of the sidebar. Import conversation accepts a MoonBit 365 share link or Cloud conversation JSON file.

The app offers `SeekMoonMobileShell/2` to each document before the frontend mounts. The [shared sidebar](../desktop/frontend/native_sidebar.mbt) publishes the account, available actions and Cloud list status. UIKit presents the drawer and sends the account and scope back with each action. The shared [Cloud history](../desktop/frontend/native_cloud_history.mbt) identifies conversations by account and session, even when their titles match.

Choose **Workspaces** for the full-screen remote project list. The top-left menu in a remote conversation opens this list directly. Select **All** or a computer to filter its projects, tap a conversation to resume it, or use the pencil beside a project to start a draft there. Pull down to refresh the device list and reconnect to computers that have come back online. A computer with an incompatible host protocol shows the same status as **Settings → Device**. The top-left sidebar button opens the main menu and the close button returns to the current conversation.

The [workspaces component](../desktop/frontend/native_workspaces.mbt) publishes devices, projects, conversation previews and the current selection. Project actions carry the account scope, device channel and project root. Opening a chat also requires its session ID. Refresh becomes available again once the current roster request finishes.

The negotiated [page lifecycle](../desktop/frontend/native_page.mbt) works independently of the sidebar, header and composer. Each snapshot includes `href` and `state`. A first load or account check reports `loading` with `inline: false`. Switching from a painted chat to another loading chat reports `inline: true`. After paint, `chat` or `ready` reveals the page.

With V2 Page, the host presents account checks, the welcome screen (`signIn`), and recovery for missing or invalid routes (`unavailable` with a localized reason). The mobile root skips the corresponding Web controls. An account-check failure or an offline device reports `ready`. The `recovery` capability supplies native retry and return actions. Hosts without it keep Web recovery. Without `page`, the Web app presents its own access pages. [Access gates](../desktop/frontend/access_gate.mbt)

If the renderer reports `crashed`, the host revokes that document’s commands. With `recovery`, UIKit offers Retry and Open Cloud independently of the failed renderer. Retry loads the bundled archive at the current route. Hosts without this capability can use the Web Reload button.

The [chat header](../desktop/frontend/native_chat_header.mbt) publishes a token and available actions. UIKit presents these actions on long press. The [transcript](../desktop/frontend/transcript/component/native_jump.mbt) offers a jump action while the reader is away from the latest message. UIKit positions both controls. Changing chats or covering the conversation retires the old actions.

[Settings navigation](../desktop/frontend/native_settings_navigation.mbt), [Devices](../desktop/frontend/native_settings_devices.mbt), [MCP](../desktop/frontend/connectors/form.mbt) and [Skills](../desktop/frontend/skills/native_toolbar.mbt) share the current presentation identity. A covered form withdraws its controls and receives a fresh token when it returns. MCP authorization opens the browser for the selected server and attempt.

## Archive compatibility

Cold start, Reload and recovery load the same `Console.webarchive` bundled with the app. Build the shell and Browser release from the same checkout, including when supplying `SEEKMOON_BROWSER_DIR`. The app supports the bundled V2 frontend only. It does not download or roll back to earlier archives. Android has a separate [Browser update and rollback policy](../android/README.md#mobile-shell-compatibility).

| Negotiated capabilities | Behavior |
| --- | --- |
| `page` | UIKit waits for the current document’s page state. Without it, a verified V2 handshake releases the launch cover. |
| `account` | After removing a credential, the frontend sends `signedOut` and retries once if posting fails. The `signIn` page also triggers a credential check. Without `page`, a transition from a known account to an empty account triggers that check. An empty startup snapshot does not. |
| `account`, `cloudHistory`, `sidebar`, `workspaces` and `presentation` | The native drawer requires all five capabilities so it can disable the menu and edge gesture while a Web dialog is open. An incomplete set keeps Web navigation. |
| `presentation` and individual controls | The composer, chat menu, transcript jump, Skills and Settings navigation each require presentation state. Each settings form requires Settings navigation. See the [page registration table](../desktop/frontend/mobile_shell/README.md#register-a-page) for the dependencies of each optional capability. Unclaimed controls stay on the Web. |
| `questions`, `notifications`, `contextMenu` | Each requires `presentation`. The host can claim question cards, in-app notifications and content menus separately. |
| `hostedSurfaces` with `presentation` and `transcript` | On iOS 26 and later, UIKit can back the Web file toolbar and any remaining Web transfer forms with glass. Without this capability, the Web controls remain interactive and native editing still works. |

Each document negotiates independently. Sign-in, history caching and downloads keep their existing platform integrations.

## Controls and editing

The [Appearance form](MoonBit365/ConsoleSettingsAppearance.swift) uses SwiftUI pickers for theme, text size, file tree layout and conversation detail. The [shared settings model](../desktop/frontend/settings_appearance.mbt) supplies the same localized options and preferences to Web and native controls. See the [mobile shell contract](../desktop/frontend/mobile_shell/README.md) for how the form is registered.

The app bundles the [shared mobile content styles](../desktop/styles/mobile_content.css) alongside the [iPhone overrides](MoonBit365/ConsoleMobile.css). WebKit injects them in that order only in trusted console documents. Keep glass, keyboard and UIKit overlay adjustments in the iPhone sheet.

Tap the account avatar in the sidebar footer to open Settings. The iPhone renders the account, appearance, engine, devices, MCP and data sections in SwiftUI when available. In Archived conversations, search by conversation or group, tap a chat to open it, or use its menu to restore or delete it. Deletion asks for confirmation. Back returns to the settings list and Close returns to the chat.

Skills uses a native list and detail view. On supported hosts you can edit schedules and view run history. The [native forms](MoonBit365/ConsoleToolForm.swift) also present device changes, initial engine setup, GitHub and conversation import, export and file sharing. On a computer with no projects, choose **Add project** to browse or create folders on that computer. The shared frontend supplies the content and handles each command. The iPhone owns the local file picker, text editing and system share sheet.

Touch and hold the chat’s top-left menu for available actions such as export or opening the file panel. Tap the exposed conversation or swipe left to close the sidebar. Returning to the foreground keeps the current WebView. After process termination the app reopens the last saved Cloud or device page by path. Unsaved drafts across process termination are not guaranteed.

The chat input uses a native multiline text view. It grows with your draft and stays above the keyboard. Return submits or accepts the current completion. Shift-Return on a hardware keyboard inserts a new line. Tap the keyboard button beside the draft to dismiss the keyboard. The attachment, send and stop buttons use the active conversation’s actions. The [SwiftUI controls](MoonBit365/ConsoleComposerControls.swift) above the text view show completions, attachment previews, approvals, queued messages and notices. Swipe the toolbar horizontally for more options in a workspace chat. Cloud chats keep the options offered by the shared console.

The `composer` domain of `SeekMoonMobileShell/2` publishes text, available actions and attachment policy to UIKit. UIKit owns selection, marked text and undo. Edits, Return and Send carry the active editor token and draft revision. When a tap includes newly committed text, the shared editor waits for that revision to render before applying the action. Changing the conversation, goal or covering presentation retires the token and pending file batches. [Shared editor](../desktop/frontend/composer/shell_editor.mbt)

The iPhone also registers [`composerControls`](../desktop/frontend/mobile_shell/README.md#composer-controls). MoonBit owns the draft, available choices, uploads and message delivery. Each tap carries the current editor revision and the token of the panel that supplied the action.

Tap an approval card to review the complete tool request or outgoing message before deciding. The [question sheet](MoonBit365/ConsoleQuestions.swift) opens from the prompt above the input. Choose an option or type your own answer. **Done** closes the sheet and retains the draft. **Skip** tells the agent to continue without answers.

Touch and hold a transcript link or file reference for its available actions. [In-app notifications](MoonBit365/ConsoleNotifications.swift) follow the configured corner. Tap a transient message to dismiss it early. These controls use the [conversation panel protocol](../desktop/frontend/mobile_shell/README.md#conversation-panels).

The `appearance` snapshot supplies the theme preference and canvas RGB channels independently of navigation. On iOS 26 and later, `hostedSurfaces` lets the Web file toolbar register its bounds. A host that omits `transfers` can also register Web transfer forms. UIKit acknowledges a captured backdrop with the form’s token. The Web form keeps handling focus and input, including while the keyboard moves or the viewport is zoomed. [Hosted layout](../desktop/frontend/mobile_shell/hosted_surfaces.mbt)

## Sign-in

On startup the iPhone checks the account in its persistent, first-party WebKit storage. Each bundled console document receives that account before its frontend module starts. Signing out or expiring the account clears the saved credential. With no saved credentials or site cookies, it shows the native welcome screen before contacting the console. The welcome screen also appears if the console requests sign-in. **Continue with email** opens the hosted email verification form. **Continue with GitHub** opens the relay’s GitHub OAuth route. Both use the system authentication browser and return to the same PKCE account start URL. A new iOS callback scheme was rejected by the hosted account start route during prototyping. Instead, the shell uses the existing [desktop PKCE protocol](../docs/remote-protocol.md#authentication): a random verifier and state, and a temporary listener bound only to `127.0.0.1` on an OS-assigned port. An accepted `/cb` redirects the browser into this app's authentication session. The listener accepts one matching reply and is closed on completion, cancellation or timeout. The code is exchanged at the relay over HTTPS; the account token never enters a URL. Only a trusted console document can receive the result in its existing `seekmoon.account.v1` store. Successful sign-in opens the bundled console at the original route, including deep links. Cancelling from the welcome screen leaves it ready for another attempt.

Keep the authentication sheet in the foreground while signing in. A dedicated, server-approved iOS callback would remove the loopback step. No server change is needed to use the documented port flow. Test the complete handoff on a physical iPhone before relying on it for distribution.

## Check the prototype

The [iOS pull request workflow](../.github/workflows/ios.yml) lints Swift and resources, runs native unit tests on macOS, and packages the simulator app without booting a simulator. Run the unit tests from the repository root with `swift test --package-path ios`.

Put logic that can run without the app host in [MoonBit365/Core](MoonBit365/Core) and its tests in [MoonBit365Tests/Core](MoonBit365Tests/Core). SwiftPM builds just these directories. Xcode includes the same files in the app and the full test suite. Both test environments use the [shared protocol fixture](../desktop/frontend/mobile_shell/fixtures/protocol.json).

To reproduce the lint checks with SwiftLint 0.65.1, run these commands from `ios/`:

```sh
swiftlint lint --strict
plutil -lint Info.plist ExportOptions.plist MoonBit365/PrivacyInfo.xcprivacy MoonBit365/*.lproj/*.strings
```

To run all UIKit and WKWebView integration tests on GitHub, use **Actions → iOS Integration**. To run locally, list installed devices with `xcrun simctl list devices available` and use an available iPhone name in this command from the repository root.

```sh
xcodebuild -project ios/MoonBit365.xcodeproj -scheme MoonBit365 \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath ios/.artifacts/simulator -parallel-testing-enabled NO test
```

The native tests use a loopback callback and disposable WebKit storage. To check the live entry point, run the same command with `-scheme LiveSmoke` on a simulator with internet access. Run it once signed out to open and cancel system sign-in for email and GitHub, then on a signed-in simulator with a recent conversation containing a message to check sidebar gestures, search, chat selection and the additional tools. Neither test suite submits real credentials.

For the remaining acceptance checks, use your own account and, for Connect, your own online host:

1. Open Cloud. Start GitHub sign-in, cancel, then try again. After completing sign-in, the same page should show your account. Quit and reopen; the account should still be available.
2. Without choosing a device, send one Cloud message and check the streamed response. Type a multiline draft with the phone keyboard open; the last line and Send should remain visible.
3. Choose **Workspaces**, select your computer, then use a project’s pencil to start a chat. Send a message and verify the same turn on the desktop. Stop a running turn; the conversation should show its stopped state.
4. Background the app or briefly disconnect the host. Return to the app; verify the selected conversation, the final state of the turn, and that reconnecting does not send it again.

**Local verification (2026-11-18):** On an iPhone 17 simulator running iOS 26.5, all three native tests passed. The hosted page opened and the live UI test cancelled and reopened the system sign-in sheet. The generic iPhone device build also compiled without signing. Separate Playwright WebKit tests at phone width exercised the hosted 0.2.56 frontend with local test data: Cloud sent one message and kept a multiline draft at reduced viewport height; Connect sent once, stopped and reconnected. That release requires host protocol 10. The protocol-8 fixture in this checkout correctly displayed “Device unavailable”; the compatible fixture from upstream commit `8a1b8e1fda22` exercised the successful path. These browser tests did not use a real account, real phone keyboard or live desktop host.

**Live Connect check (2026-11-23):** The iPhone 17 simulator opened a real Mac workspace with both the hosted frontend and desktop on 0.2.60 (host protocol 14). From the iPhone sidebar, select **Work** (`</>`), tap the Mac's project, then tap the pencil to start a conversation. With the API key configured in the desktop app's isolated Codex login, selecting GPT-6.2-Sol and sending “只回复 OK” produced “OK” on the phone. The Mac recorded that same turn once.

If Work is missing, first check **Settings → Connections → Remote access** on the Mac. On the network used for this check, the desktop's direct connection to the relay timed out even though a browser could reach it through the system proxy. With DOVE in virtual network adapter mode the desktop showed **Online**, and reopening the iPhone app refreshed its device list. Changing the OpenAI key does not affect device registration.
