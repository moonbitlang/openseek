# `desktop/frontend/ssh`

Application-level SSH host management, connection lifecycle, authentication,
and modal UI component for the Desktop frontend.

## Ownership Boundary

This package owns SSH domain state and UI:

- Host profiles (`hosts`), profile loading/saving/renaming/removing
- Connection attempts, epochs, progress phases, single auto-retry on unexpected
  loss, cancellation, and stale-event fencing
- Authentication challenges, submit deduplication, and DOM-only secret handling
- SSH modal state (Add / Details / Rename / Confirm Remove / Auth)
- Narrow reactive views (`overlay`, `settings_section`, `context_bar`,
  `onboarding_status`) and read projections (`host_statuses`,
  `connection_notice`)

The application / navigation layer (`desktop/frontend`) owns:

- Cross-host device registry, conversations, and active channel focus
- Navigation destinations (`SshPendingOpen` / `SshOpenTarget` in
  `AppNavigation`) when opening an offline SSH project, session, archived
  session, or project picker, plus supersession and `chat_navigation_generation`
  checks

SSH never inspects sessions, archived sessions, navigation generations, or
`ProjectPicker`.

## Lifecycle & Mounting Contract

Create one instance at the application root and pass the opaque `Ssh` handle to
any consumer that needs SSH reads, commands, or local views:

```moonbit
let ssh = @ssh.create(
  desktop~,
  locale~,
  focused~,
  online_hosts~,
  local_ready_gen~,
  connection_request~,
  on_event~,
)
```

### Important: Always Mount `@ssh.overlay` Unconditionally at the Root

Mount `@ssh.overlay(ssh~, locale~, on_open_sub?)` **once, unconditionally, in
the application root fragment** (never omit it or gate it behind `if open`):

```moonbit
let ssh_overlay = memo(@ssh.overlay(ssh~, locale~, on_open_sub~))
```

Why this is required:

- `@ssh.create` receives two declarative `Val` drivers from the application:
  - `local_ready_gen : Val[Int32]` — loads SSH profiles when the local desktop
    bridge connects (`gen > 0`) or reconnects.
  - `connection_request : Val[ConnectionRequest?]` — initiates `Connect(host)`
    when navigation requests an offline SSH host.
- Because Rabbita's `Val` graph is lazily evaluated, those `switch_by` drivers
  are attached to a private `effects : Val[Unit]` field on `Ssh` and wired into
  the outer `map2` of `@ssh.overlay` (outside `@modal.view`).
- While `@ssh.overlay` is mounted at the root, both drivers remain active even
  when the modal is closed (`@html.nothing`). Because `effects` always produces
  `Unit` (`() == ()`), firing a driver does not re-render or diff the modal DOM.
- If `@ssh.overlay` is not mounted—or is conditionally unmounted while closed—
  profile loading and offline auto-connect will not trigger.

## Event Flow

- **Inbound native events**: When `desktop=true`, `@ssh.create` subscribes
  directly to Proton's `"openseek.ssh.event"` stream via `@bridge.ssh_events`,
  bypassing root `Model` / `Msg` forwarding.
- **Imperative UI triggers**: Consumers invoke methods on `Ssh` directly
  (`open_add`, `open_details`, `select_host`), which return `@cmd.Cmd`.
- **Upward domain events**: `@ssh` emits only cross-domain `Event` values via
  `on_event` (`ModalOpenChanged`, `ProfileRegistered`, `HostRemoved`,
  `BridgeReady`, `BridgeUnavailable`, `ConnectFailed`, `HostMismatched`,
  `Notification`, `PickProjectRequested`, `PickProjectCancelled`).

## Reactive Projections

All views and read methods project narrow `#derive(Eq)` structs before building
HTML or formatted strings so Rabbita cuts off unrelated updates:

- Typing in the Add/Rename modal does not rebuild `settings_section`,
  `context_bar`, `onboarding_status`, or `connection_notice`.
- Background connection updates on host B do not rebuild an open Details modal
  or terminal notice for host A.
