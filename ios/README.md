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

To upload from GitHub Actions, trigger **Actions → iOS TestFlight** (`workflow_dispatch`). Leave `version` empty to use `MARKETING_VERSION` from the Release build settings, and `build_number` defaults to `github.run_number`. Uncheck `upload` for a dry run that runs unit tests and verifies the Release archive without touching App Store Connect.

To upload manually from Xcode, select **Any iOS Device (arm64)**, run **Product → Archive**, and choose **Distribute App → App Store Connect**.

The Xcode build packages the shared Browser release as `Console.webarchive`. A persistent WKWebView loads its HTML, scripts, styles and other assets locally at the original HTTPS Cloud or device URL. Cloud chats need no computer; for Connect, turn on Remote access in the desktop app, sign in with the same account and open **Navigation → Workspaces** and choose the project. The shared MoonBit/Rabbita page owns conversation history, streaming, approvals, stop and reconnection. The iPhone does not run an agent. Sign-in, sending messages and fetching new history require internet access. Previously opened Cloud conversations can be read offline. If a conversation has no cached history, the chat keeps its navigation menu and offers Retry for that conversation. Signing out clears the account’s cached history. While a saved workspace opens, a native loading screen stays visible until the console renders. A slow or failed load offers Retry and Open Cloud.

Find exported conversations and downloaded workspace files in **Files → Browse → On My iPhone → MoonBit 365**. Downloading the same filename again keeps both copies.

The shell appends `SeekMoonIOS/0.1.0` to the WebView user agent. The frontend ships from the same checkout as the shell. The shell hides the client-install promotion on iPhone. Swipe right from the left edge to open the native sidebar, which occupies 77% of the screen up to a maximum of 360 points. On a Cloud chat the top-left menu opens this sidebar too. Tap the magnifying glass to search recent Cloud conversations. Long titles end in an ellipsis. New Chat stays at the bottom of the sidebar. Import conversation accepts a MoonBit 365 share link or Cloud conversation JSON file.

The shared sidebar component publishes the signed-in account, available shortcuts and Cloud list status through `consoleSidebarV1`. A state event carries the catalog or `null`. An open event names the account requesting the drawer. The shell calls `window.consoleSidebarV1.perform(account, action)` in the page. It returns `true` when the current account can perform that action. An Android shell can consume the same events as JSON text through `openseekAndroidSidebarV1` and use the open event to present its drawer. An explicit web button anchors the UIKit overlay and restores keyboard focus after modal actions. [Shared sidebar component](../desktop/frontend/native_sidebar.mbt)

Choose **Workspaces** for the full-screen remote project list. The top-left menu in a remote conversation opens this list directly. Select **All** or a computer to filter its projects, tap a conversation to resume it, or use the pencil beside a project to start a draft there. Pull down to refresh the device list and reconnect to computers that have come back online. A computer with an incompatible host protocol shows the same status as **Settings → Device**. The top-left sidebar button opens the main menu and the close button returns to the current conversation.

Workspaces uses the shared `consoleWorkspacesV1` component. MoonBit publishes the signed-in account’s devices, projects, conversation previews and current selection, or `null` when the account is unavailable. Each project carries an ID with `account`, `channel` and `root`. The shell passes that ID to `newConversation(project)`, `openConversation(project, session)` or `showMore(project)`. Each returns whether the current project accepted the action. `refreshDevices(account)` returns a promise that settles when the roster request finishes. Pulling again joins the same request.

The iOS shell registers the WebKit message handler `consoleWorkspacesV1`. An Android shell can opt in by registering `openseekAndroidWorkspacesV1` before the frontend starts and decoding the same snapshots from JSON text. Both call `window.consoleWorkspacesV1` in the page. The frontend keeps the existing roster and refresh controls for shells without the V1 channel. [Shared Workspaces component](../desktop/frontend/native_workspaces.mbt)

The negotiated `page` domain of `SeekMoonMobileShell/2` works independently of the sidebar, header and composer. V1 shells receive the same snapshots through `consolePageV1` on iOS or `openseekAndroidPageV1` on Android. Each snapshot includes `href` and `state`. A first load or account check reports `loading` with `inline: false`. Switching from a painted chat to another loading chat reports `inline: true`. After paint, `chat` or `ready` reveals the page. [Shared page lifecycle](../desktop/frontend/native_page.mbt)

With V2 Page, the host presents account checks, the welcome screen (`signIn`), and recovery for missing or invalid routes (`unavailable` with a localized reason). The mobile root skips the corresponding Web controls. An account-check failure or an offline device reports `ready` so the user can retry or return to Cloud from the Web page. Ordinary browsers and V1 shells retain the Web access pages. [Access gates](../desktop/frontend/access_gate.mbt)

If the renderer shows its recovery page, it immediately reports `crashed` for the current URL and revokes that document’s native commands. The host dismisses native controls, reveals the web Reload button and ignores further state from that document. Reload commits a new document with fresh commands.

The chat header publishes its menu through `consoleChatHeaderV1`. Each snapshot contains a `token` and an `actions` list with stable IDs and localized titles. UIKit presents these items on long press and calls `window.consoleChatHeaderV1.perform(token, id)` when an item is selected. The component clears the menu with `null` and rechecks the conversation when executing a queued action. Android shells can opt in through `openseekAndroidChatHeaderV1` to receive the same snapshots as JSON text. [Shared chat header component](../desktop/frontend/native_chat_header.mbt)

When the reader scrolls up, the transcript publishes a token and localized label through `consoleTranscriptV1`. The iOS 26 jump button uses a WebKit anchor for placement and calls `window.consoleTranscriptV1.jumpToLatest(token)` to resume following new messages. Reaching the bottom or leaving the conversation clears the action. Android shells can opt in through `openseekAndroidTranscriptV1`. [Shared transcript action](../desktop/frontend/transcript/component/native_jump.mbt)

Settings navigation publishes the current page and available sections through `consoleSettingsNavigationV1`. The drawer opens the overview. Shortcuts to a specific section open that section directly. The shell calls `window.consoleSettingsNavigationV1.perform(token, id)` with a section ID, `back` for the overview, or `close` to dismiss Settings. Android shells can opt in through `openseekAndroidSettingsNavigationV1`. [Shared settings navigation](../desktop/frontend/native_settings_navigation.mbt)

The Devices page in Settings receives the device roster through `consoleSettingsDevicesV1`. Each row carries its device ID, localized connection status and available actions. The shell sends the displayed token and selected action ID to `window.consoleSettingsDevicesV1.perform(token, id)`. The component publishes `null` while another dialog covers the page and issues a fresh token when the user returns. Android shells can opt in through `openseekAndroidSettingsDevicesV1` to receive the same JSON as text. [Shared device settings component](../desktop/frontend/native_settings_devices.mbt)

Cloud MCP uses `consoleSettingsMCPV1`. A `state` message carries a token and the connector form used by the Web page, including localized statuses, device codes and available actions. The shell calls `window.consoleSettingsMCPV1.perform(token, id)` for each tap. Opening the provider returns an `openAuthorization` message with the current token and HTTP(S) URL. The shell opens it in the browser. A covered or closed form publishes `null`. Android shells can opt in through `openseekAndroidSettingsMCPV1`. [Shared connector form](../desktop/frontend/connectors/form.mbt)

Skills and other available tools have their own rows. Tap the account avatar in the sidebar footer to open Settings with the account, available sections and account preferences. Use Back within Settings and the close button to return to the chat. The Devices list and supported MCP forms use native controls. MCP shows each server’s authorization status and any device code. In Archived chats, search by conversation or group name, tap a chat to open it, or use its menu to restore or delete it. Deletion asks for confirmation. Archived chats and the other web settings editors share the native navigation bar. The Skills library and skill detail use a full-screen iPhone layout. Touch and hold the chat’s top-left menu for available actions such as export or opening the file panel. Opening the sidebar shifts the live conversation to the right. On iOS 26 the sidebar, chat menu, chat input, jump-to-latest button, the file toolbar, and native settings cards use system Liquid Glass. Composer choices use the iPhone system picker. Import, export, and file-share dialogs keep their live web forms over native glass, with a web material fallback. Reduce Transparency gives these forms an opaque surface. The welcome buttons, sidebar search, account controls, and recovery actions also use system glass. Tap the exposed conversation or swipe left to close the sidebar. If the console layout is unrecognized, its original menu remains available. Returning to the foreground keeps the current web view; after process termination the app reopens the last saved Cloud or device page (path only). Unsaved drafts across process termination are not guaranteed.

The chat input uses a native multiline text view. It grows with your draft and stays above the keyboard. Return submits or accepts the current completion. Shift-Return on a hardware keyboard inserts a new line. Tap the keyboard button beside the draft to dismiss the keyboard. The attachment, send and stop buttons use the active conversation’s actions. The shared console owns draft storage, upload progress, attachment previews, model selection and message delivery.

The bundled composer publishes its current text, available actions and attachment policy to UIKit through `consoleComposerV1`. Edits carry the active editor’s token and a revision so a delayed keystroke cannot reach another conversation or its goal. UIKit owns selection, marked text and undo. The [composer subscription](../desktop/frontend/composer/native_editor.mbt) publishes the active editor and routes native input through the same edit, completion and submit actions as the browser.

## Sign-in

On startup the iPhone checks the account in its persistent, first-party WebKit storage. Each bundled console document receives that account before its frontend module starts. Signing out or expiring the account clears the saved credential. With no saved credentials or site cookies, it shows the native welcome screen before contacting the console. The welcome screen also appears if the console requests sign-in. **Continue with email** opens the hosted email verification form. **Continue with GitHub** opens the relay’s GitHub OAuth route. Both use the system authentication browser and return to the same PKCE account start URL. A new iOS callback scheme was rejected by the hosted account start route during prototyping. Instead, the shell uses the existing [desktop PKCE protocol](../docs/remote-protocol.md#authentication): a random verifier and state, and a temporary listener bound only to `127.0.0.1` on an OS-assigned port. An accepted `/cb` redirects the browser into this app's authentication session. The listener accepts one matching reply and is closed on completion, cancellation or timeout. The code is exchanged at the relay over HTTPS; the account token never enters a URL. Only a trusted console document can receive the result in its existing `seekmoon.account.v1` store. Successful sign-in opens the bundled console at the original route, including deep links. Cancelling from the welcome screen leaves it ready for another attempt.

Keep the authentication sheet in the foreground while signing in. A dedicated, server-approved iOS callback would remove the loopback step. No server change is needed to use the documented port flow. Test the complete handoff on a physical iPhone before relying on it for distribution.

## Check the prototype

From the repository root, list installed devices with `xcrun simctl list devices available`. Substitute an installed iPhone name for `iPhone 17` if necessary:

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
