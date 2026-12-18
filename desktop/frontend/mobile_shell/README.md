# Mobile shell V2

Each host offers its capabilities at document start. Use the set returned by
[negotiation](protocol.mbt) for that document. A host can adopt one settings
page at a time while the other pages keep their Web forms. The iOS host
[registers the native pages](../../../ios/MoonBit365/ConsoleNavigation.swift).
Other clients can keep their current offers unchanged. Registration never
depends on a platform name.

## Add a capability

1. Add a `Domain` and its entry in the [V2 registry](protocol.mbt). The wire
   name and registry order are observable. List every required domain in the
   original host offer, including transitive requirements. Sidebar and
   Workspaces require each other. Unknown and repeated offers are harmless.
2. Pick the feature that owns the lifetime. Document and Navigation publish
   their own initial state. Other features start with a null snapshot.
   Conversation, Overlay, Preferences, Tool and RecoveryPanel bind each
   non-null snapshot to a presentation. Editor uses the composer owner.
   Effects covers host rendering and save callbacks. Keep dynamic visibility in
   [presentation.mbt](presentation.mbt) and permissions in the component.
3. Bind an [endpoint](commands.mbt) in the component that owns the action.
   Publish the current view with `state` and clear it on close. Keep side
   effects out of snapshots. Preserve the Web path whenever negotiation
   omits the feature. Add representative states and commands to
   [protocol.json](fixtures/protocol.json) and exercise both ownership paths.
4. On iOS, decode in [ConsoleShellRoute](../../../ios/MoonBit365/ConsoleShellRoute.swift)
   and apply or retire controls in [ConsoleNavigation](../../../ios/MoonBit365/ConsoleNavigation.swift).
   Register the offer there once rendering and command dispatch work. Other
   hosts can adopt the same domain independently using the Android steps below.

Editor and Controls share [one owner and command handler](../composer/shell_editor.mbt).
The editor owns the draft revision, IME commits and send intent. Controls have
their own snapshot token so a draft edit can leave the toolbar unchanged.
Approval actions follow the editor. Questions follow the active question
request and can coexist with an approval.

## Register a page

Offer `presentation` and the dependencies in the table alongside the desired
capability. For example, a client can offer `presentation`, `settingsNavigation`
and `settingsData` to own the settings list and Data while hosting the other
settings sections in the WebView.

| Capability | Additional dependencies | Scope |
| --- | --- | --- |
| `settingsGeneral`, `settingsAppearance`, `settingsEngine`, `settingsDevices`, `settingsMCP`, `settingsData` | `settingsNavigation` | The corresponding section under `settings`. Device and MCP page IDs are `remote` and `connectors`. |
| `deviceDialogs` | `settingsNavigation`, `settingsDevices` | Add and remove a device |
| `projectPicker` | | Browse host folders, edit a path, create a folder and add a project |
| `skillsContent` | `skills` | Skills list and detail under the Skills toolbar |
| `schedules` | | Schedule list, editor and run history |
| `apiSetup` | | First-time engine configuration |
| `transfers` | | Conversation and GitHub import, conversation export and file sharing |
| `exportSave` | `transfers` | Report the outcome of a system save to the exporting document |
| `chatBanner` | | Read-only bottom bar instead of the editor for archived or scheduled conversations |
| `overview` | | Conversation overview `Form` with token-scoped actions |
| `workspacePanel` | | On-demand right panel with tabs, launcher, `content` form items, optional viewer and confirmation |
| `inlineSurfaces` | | Native transcript and project interactions, media events and selection quotes |
| `composer` | | Text editing, file selection, send, stop and goal submission |
| `composerControls` | `composer` | Menus, completions, attachments, approvals, queue and context above the editor |
| `questions` | | Active Cloud or workspace question while the transcript is visible |
| `notifications` | | In-app notifications, including checkout progress and failure details |
| `contextMenu` | | Content actions for transcript links and file references |
| `recovery` | `page` | Account, device, route and conversation recovery and empty workspaces |

### Transcript-only mode

`transcriptOnly` requires the complete native UI offer listed in the
[registry](protocol.mbt), including `page`, `recovery`, navigation, all tool
and settings pages, the editor and conversation overlays. Android uses this
mode to render only the transcript and its inline content in the WebView.
`exportSave` is optional and negotiated separately. Android offers neither
`hostedSurfaces` nor `composerCloudOnly`; the same editor serves Cloud and
Device. Hosts that omit `transcriptOnly` retain their existing rendering paths
(Web, Desktop and iOS). Mobile devices do not support Terminal; there is no
`terminal` V2 domain.

### Export save completion

Offer `exportSave` with `presentation` and `transfers`. Opening the system
picker is not a successful save. Send the `exportSave` command `saveResult`
exactly once for the pending export, to the originating document. In `data`,
use the export's nonblank `requestId` (not the command envelope's new request
ID) and one terminal `status`:

* `saved` after writing the file, with optional `displayName` (nonblank or null);
* `cancelled` when the user cancels;
* `failed` with a nonblank `reason` when the save fails.

Do not replay a result after the request settles or the document changes.

## Rendering and actions

[Native panels](../native_panel.mbt) publish a snapshot for the current
`presentationId`. The shared component owns the state, available actions,
validation and requests. Render only the active presentation. A null snapshot,
new presentation or new document retires the old controls and queued input.
The recovery panel appears over the conversation while the presentation kind
is `none`. It leaves the navigation menu available.

General, Engine, Data and the other tool pages use [ordered form items](form.mbt).
Render section labels, text, fields, toggles, buttons and pickers using the
platform's own controls. The [iOS renderer](../../../ios/MoonBit365/ConsoleToolForm.swift)
also handles archived conversations, documents, external links, sharing and file
selection. Appearance, Devices and MCP retain their dedicated snapshots.

Send the selected control or option ID as the command action in its own domain.
Include the current `token` in `data`. Only a field edit carries a string
`value`, including an empty string to clear it. Password fields publish
`hasValue` without the secret. For a file import, enforce the advertised
`maxBytes` while reading and send the UTF-8 JSON text to the file control.
Wait for an edit to finish before submitting the next edit or Save. Use the
latest token in the same presentation. Controls disabled or absent from the
current snapshot have no registered handler.

The shared Transcript stays in the WebView. Hosting a page natively removes
its Web controls while keeping the shared MoonBit runtime and the current
conversation alive.

## Composer controls

Offering only `composer` keeps the surrounding controls on the Web. Offer
`composerControls` together with `presentation` and `composer` once the host
can render the [toolbar and completions](../composer/native_controls.mbt) and
[context and attachments](../composer/native_context.mbt).

* Match `editorToken` to the visible editor's `token`. Replace all items on
  each update. A null panel or editor replacement clears the controls and images.
  An `images` array replaces the image data URLs for this editor. A null
  `images` field retains the previous array. Image chips index into it.
* Present the supplied controls in the host UI. Options carry an `action`,
  selection and optional group or detail. A session can have no toolbar.
* Send taps as `composer` commands with action `control`. Include the editor
  `token`, committed `text` and `revision`, the panel token as `snapshot` and
  the selected action's opaque `id`. Capture the tokens when presenting a
  menu. The shared editor rejects disabled, covered or replaced controls.
  The [shared examples](fixtures/protocol.json) pair `composerControls` with
  `control`.

## Conversation panels

These capabilities are independent. Each requires `presentation` and uses the
same scoped control commands as the other panels. The
[shared fixtures](fixtures/protocol.json) include state and command examples.

* `chatBanner` replaces the composer, including its controls. Render the title,
  detail and optional action. `overview` uses standard form actions without
  edits. `workspacePanel` accepts edits as well as actions; use its current
  token for tabs, launcher, content, viewer and confirmation controls.
* `inlineSurfaces` presents `subagent`, `artifactFollowup`, `projectMenu` or
  `reviewChanges` with scoped controls. Its `openMedia` event supplies `src`
  and `alt` to the native viewer. For a transcript selection, send action
  `quote` with nonblank `data.text` instead of a form token.
* `questions` carries the current step in `items`. Keep the sheet open across
  changes to its form `token`. A new `request` replaces the whole question and
  cancels pending edits. Send free text as `answer` with a string `value`.
  Use the supplied choice, paging, primary and skip controls. Dismissing a
  local sheet leaves the draft intact. Only the skip action skips a request.
* `notifications` carries a stack of messages and a `corner`. The shared
  runtime expires transient messages. Send only the provided dismiss and
  detail controls, including when another page covers the conversation.
* `contextMenu` supplies the target in `title`, available actions in `items`
  and a separate `copy` control. After the copy command completes successfully,
  write the displayed target to the platform clipboard. Send `cancel` on
  dismissal. A menu accepts one action. The content component handles
  right-click, keyboard and touch requests.
* Approvals still use `composerControls`. A notice with `approval` includes
  its message/tool distinction, summary and sending state. Show the complete
  `detail` as literal text and use the editor and snapshot tokens for both
  inline decisions and expanded review.

## Android adoption

Implement the UI and bridge handlers first. Adding a capability to the offer
allows MoonBit to withdraw the corresponding Web controls immediately.

1. Decode the page snapshot in [MobileShellPanels.kt](../../../android/app/src/main/java/com/moonbit/openseek/MobileShellPanels.kt).
   Settings and Skills use existing presentation kinds. For a standalone kind,
   also teach `presentation` to accept the new kind and page combination.
   [The presentation selector](../mobile_presentation.mbt) and
   [sheet definitions](../native_sheet.mbt) specify these combinations.
2. Route the scoped state in [ShellState.kt](../../../android/app/src/main/java/com/moonbit/openseek/ShellState.kt)
   and send controls through [MobileCommand.kt](../../../android/app/src/main/java/com/moonbit/openseek/MobileCommand.kt).
   Handle the token and edit value as described above.
3. Add the implemented capability and dependencies to `CAPABILITIES` in
   [MobileShellSession.kt](../../../android/app/src/main/java/com/moonbit/openseek/MobileShellSession.kt).
   Use the [shared examples](fixtures/protocol.json) to check decoding
   and test with the capability both enabled and omitted.

## Native Appearance settings

Offer `settingsAppearance` with `settingsNavigation` and `presentation` once
the native form and its actions are ready. The independent `appearance`
capability keeps the host theme and canvas in sync. Offering it alone leaves
the Web form available.

1. On the `settings` presentation with page `appearance`, display the
   [form snapshot](../native_settings_appearance.mbt) for the current
   `presentationId`. Render each group's rows using the supplied labels,
   descriptions, options and selection. The host chooses the controls.
2. Send the selected option's opaque `id` as the `settingsAppearance` command
   action with the current form `token` in `data`. The shared frontend applies
   and persists the preference. Read the selection from the next snapshot.
3. Replace the token together with its form. Discard the controls on a null
   snapshot, presentation change or document replacement.

The [shared fixtures](fixtures/protocol.json) pair `settingsAppearance` with
`chooseDark`. The [iOS implementation](../../../ios/MoonBit365/ConsoleSettingsAppearance.swift)
shows one way to present the options. A host keeping the Web form can continue
to offer native navigation without registering this capability.
