# Mobile App Design & Style Constraints

Canonical design, interaction, and visual rules for MoonBit 365 mobile apps (Android & iOS).
Protocol wire details live in [Mobile Shell V2](../../desktop/frontend/mobile_shell/README.md); build and release commands live in [android/README.md](../../android/README.md) and [ios/README.md](../../ios/README.md).

## 1. Ownership & Architecture Boundaries

- **Transcript-only WebView rule**: Content belonging to the message stream and scrolling with messages (messages, streaming deltas, Markdown, code blocks, math, inline media, tool output, inline fold/expand, scroll anchor, text selection) lives in the single persistent WebView Transcript. Every control that changes app navigation, covers the stream, or operates independently of a message belongs to native UI (Jetpack Compose / SwiftUI & UIKit).
- **Platform-native UI & idiomatic style**: Each platform builds its shell with its own native UI toolkit and canonical design language — **Jetpack Compose + Material 3** on Android, **UIKit / SwiftUI + Apple Human Interface Guidelines** on iOS. Share semantic colors, product boundaries, and functional invariants, not pixel-identical layouts. **Where platform conventions diverge or cannot be unified cleanly, respect each platform's own idiomatic design and explicitly allow differences** (e.g., navigation transitions, sheet vs. full-screen presentation, typography/touch metrics, elevation vs. translucent materials, system pickers, and OAuth handoff); never force Android to imitate iOS chrome or vice versa.
- **Single source of business truth**: Shared MoonBit code owns session data, accounts, routing, action availability, validation, networking, reconnection, and persisted preferences. Native shells keep only local UI state (focus, scroll position, expansion, IME composition, in-flight edit queues, and system pickers). Never duplicate business state machines or infer action semantics from localized titles.
- **Bundled frontend only**: Mobile apps always serve the frontend bundled from the same checkout on the trusted `https://moonbit365.com` origin. Never add independent frontend hot-updaters, secondary WebViews, cleartext/mixed content, or `file://` URL access.
- **Explicit mobile exclusions**:
  - **No Terminal on mobile**: Mobile devices never expose Terminal (not even on tablets, foldables, or landscape viewports > 760 CSS px, nor via keyboard shortcuts or `!` shell notices).
  - **No Desktop-only surfaces**: Do not port SSH modals, local host HTML embedded previews, or desktop download promoters.
  - **No legacy Android flags**: Android must not offer `hostedSurfaces` (iOS 26 visual hosting) or `composerCloudOnly` (Cloud and Device share one native composer).

## 2. Visual System & Style Constraints

### Palette & Theme Alignment

Native light/dark colors must stay aligned with the shared semantic palette in [palette-light.css](../../desktop/styles/palette-light.css) and [palette-dark.css](../../desktop/styles/palette-dark.css) (Android: [ConsoleTheme.kt](../../android/app/src/main/java/com/moonbit/openseek/ConsoleTheme.kt)).

| Role | Light | Dark | Usage |
| --- | --- | --- | --- |
| Canvas | `#FFFFFF` | `#191919` | Primary chat & transcript background |
| Grouped background | `#F5F5F7` | `#121212` | Settings / form grouped canvas |
| Surface / Card | `#FAFAFA` / `#FFFFFF` | `#1F1F1F` / `#222222` | Grouped rows, list cards, dialogs |
| Composer surface | `#FFFFFF` (border `#E5E5E5`) | `#303030` (border `#434343`) | Floating input pill |
| Primary / Secondary text | `#191919` / `#565D68` | `#F1F1F1` / `#A3A3A3` | Titles, body, subtitles, metadata |
| Outline / Divider | `#E5E5E5` | `#303030` | Hairline separators & surface borders |
| Accent | `#315FE5` | `#257DDF` | Primary actions, selection, links |
| Success / Online | `#176B46` | `#3FD089` | Online status, positive indicators |
| Warning | `#875A16` / `#9A6700` | `#E3B341` | Caution banners, incompatible host |
| Danger | `#C0453B` | `#FF8A80` | Destructive buttons & error text |

- Consume the V2 `appearance` snapshot to sync native theme mode (`system` | `light` | `dark`), system bar icon polarity, and root canvas RGB.
- Do not inject theme/layout override CSS from Android into the WebView; the bundled frontend owns transcript styling. (iOS limits injection strictly to `mobile_content.css` plus minimal platform chrome adjustments.)

### Surface Hierarchy & Component Selection

Match each interaction to each platform's own canonical controls and visual conventions (Material 3 on Android; HIG on iOS) — never cram every tool into a single generic bottom sheet, and allow platform-appropriate differences in surface style, chrome, and transitions:

- **Floating conversation controls**: Rounded floating surfaces (`24dp` pill for Composer, subtle border + omnidirectional shadow) with a smooth canvas fade above the input. The editable Composer and read-only `chatBanner` (archived / scheduled) are **mutually exclusive** — never render both.
- **Anchored menus & short `ModalBottomSheet`**: Short contextual actions (`contextMenu`), short pickers (≤ 6–8 items), and short transfer flows (`export`, `file` share, `import`) keeping the conversation visibly behind them.
- **Explicit `AlertDialog`**: Irreversible or high-impact confirmations (remove device, delete archived chat, GitHub checkout conflict, artifact follow-up confirmation, account deletion confirmation).
- **Full-screen destinations**: Settings, Skills, Schedules, Project Picker, GitHub repository import, Workspaces, Conversation Overview, and Workspace/File Panel. Long option lists (> 6–8 items, e.g., model/branch pickers) use a scrollable/searchable sheet or page rather than an oversized dropdown.
- **Inline notifications & async questions**:
  - Notifications stay visible over both conversations and full-screen tools/settings; follow shared expiration without duplicate client timers.
  - Arriving async `questions` must not steal focus from active composer typing; surface a compact floating entry bar above the composer and preserve local drafts across token rotations for the same `request`.

## 3. Layout, Input, Accessibility & Navigation

- **Touch targets & accessibility**: Every interactive control must have at least a `48dp` (Android) / `44pt` (iOS) touch target and explicit accessibility labels. Support light/dark themes, dynamic font scaling, RTL, hardware keyboard focus, and TalkBack/VoiceOver.
- **Single foreground modality**: Only one foreground modal/sheet/dialog may be active at a time. When a full-screen surface, drawer, or modal covers the transcript, disable WebView touch, focus, and accessibility traversal without destroying the document.
- **Insets, IME & scroll stability**:
  - Use edge-to-edge system bar insets cleanly without duplicating padding in HTML.
  - Keep the transcript viewport stable during IME open/close (Android: `windowSoftInputMode="adjustNothing"` + `interactive-widget=overlays-content`).
  - Preserve reading anchor: follow streaming output only when already at the bottom; never force-scroll when the user has scrolled up.
  - Preserve cursor, selection, and CJK/IME composition text across snapshot updates; never let echo snapshots overwrite active composition.
- **Responsive layout**:
  - Compact width (`< 600dp` on Android): single-column swipeable sidebar (`ViewPager2` on Android; edge gesture on iOS).
  - Wide screens (`>= 600dp`): persistent/collapsible sidebar and split detail panes (Settings, Workspace Panel, Overview). Window resize or rotation changes layout only — never re-triggers navigation or drops selection.
- **Back navigation priority** (Android gestures, hardware Back, and toolbar Back):
  1. Active IME (dismiss keyboard first)
  2. Topmost transient UI (media viewer → context menu → question sheet → inline surface → transfer/device/setup/project sheet or dialog)
  3. Tool detail/edit page (Schedules edit → Skills detail → Settings subsection)
  4. Full-screen tool root / Workspaces / Sidebar drawer
  5. Shared WebView history → move task to background
  - Locally collapsing a `questions` sheet **never** sends `skip`. Predictive back cancellation commits no action. Never issue history back while an async confirmation is pending.

## 4. Security, Platform Handoffs & Failure Recovery

- **Credentials & sensitive fields**: Password fields receive only `hasValue: Bool`; never echo secrets, log them, or persist them in restorable UI state.
- **External auth & previews**: OAuth sign-in and Cloud HTML previews open in the system browser / Auth Tab with PKCE and strict origin/state validation; never expose the native bridge to external origins or embed credentials in URLs.
- **File transfers**:
  - Downloads use system document storage (Android SAF `ACTION_CREATE_DOCUMENT` / iOS Files). Opening the picker is never reported as success; report exactly one terminal outcome (`saved` with actual display name if known, `cancelled`, or `failed`) scoped to `(documentId, requestId)` without duplicate Toasts.
  - Imports read local content URIs with strict streaming byte limits (`maxBytes`), never passing remote workspace paths to local file pickers and never clearing sibling inputs on cancel.
- **Native recovery**: Missing WebView bridge support prompts to update Android System WebView. Stalled handshake, main-frame failure, renderer crash (`onRenderProcessGone`), or unexpected `web` presentation in `transcriptOnly` mode transitions to a native recovery screen (Retry / Open Cloud) with non-PII diagnostics (domain and reason only) — never exposing raw Web chrome or a blank scrim.
