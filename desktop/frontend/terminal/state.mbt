// The terminal panel's public state machine: a set of terminal tabs, each
// backed by one PTY session on the host and one emulator instance in the
// DOM (see host.mbt). Tabs are grouped by device channel and workspace — the
// panel shows only the active conversation's group, and every group's shells
// stay alive while the user looks elsewhere.

///|
/// Which device/workspace a tab belongs to. The channel is part of the
/// workspace grouping and selects the bridge used to drive that tab; terminal
/// UUIDs themselves need no channel scope.
/// Main-checkout conversations in the same registered project directory on
/// one device share a group. A worktree is a separate group keyed by its
/// registered project and worktree name, while a scratch group is keyed by
/// its conversation. This prevents a worktree chat from ever displaying or
/// driving a shell whose cwd belongs to the main checkout.
#derive(Eq)
priv enum WorkspaceKey {
  Project(@interop.ChannelId, @common.Uri)
  Worktree(@interop.ChannelId, @common.Uri, String)
  Scratch(@interop.ChannelId, String)
  Cloud(account~ : String, session~ : String, epoch~ : Int32)
}

///|
fn WorkspaceKey::channel(self : WorkspaceKey) -> Connection {
  match self {
    Project(channel, _) | Worktree(channel, _, _) | Scratch(channel, _) =>
      Host(channel)
    Cloud(account~, session~, epoch~) => Cloud(account~, session~, epoch~)
  }
}

///|
/// Transport ownership, independent of the tab and xterm state machine.
using @pty {type Connection}

///|
#derive(Eq)
priv enum TabPhase {
  /// Waiting for the emulator to mount and report its initial grid size.
  Waiting
  /// `terminal.open` has been dispatched with `sent_size`; awaiting reply.
  Opening(sent_size~ : @xterm.Size)
  /// Live PTY session bound to its exact physical transport.
  Running(@pty.Session)
  /// Opening or driving the session failed.
  Failed(message~ : String)
  /// A command tab whose command ended and whose result is being read from
  /// its screen; the tab retires when that report lands.
  Exited(code~ : Int32)
}

///|
/// Session exit that arrived before its `terminal.open` reply.
#derive(Eq)
priv struct EarlyExit {
  connection : Connection
  transport : @pty.TransportId?
  id : String
  code : Int32
}

///|
/// What a command tab runs: one `!` command from the composer, in place of
/// the interactive shell. `shell` is the root's id for that submission, which
/// names it again when the tab reports the command's result.
#derive(Eq)
priv struct TabCommand {
  shell : String
  text : String
}

///|
/// Targeted focus request for a specific tab key. Only the matching widget
/// consumes `seq`, preventing background or newly mounted command tabs from
/// stealing composer focus.
#derive(Eq)
priv struct FocusRequest {
  key : String
  seq : Int32
}

///|
/// One terminal tab. `key` is the panel's own stable handle (the emulator
/// widget is keyed by it, and it exists before the host names the session);
/// `phase` carries the bound `@pty.Session` once `terminal.open` replies.
/// `session`/`workspace_path` are the binding the tab was opened with —
/// restarts reuse them, so a tab never migrates between workspaces.
#derive(Eq)
priv struct Tab {
  key : String
  workspace : WorkspaceKey
  workspace_label : String
  session : String
  workspace_path : @common.Uri?
  phase : TabPhase
  /// Latest grid reported by this tab's emulator (`EmulatorReady` / `ViewportResized`).
  size : @xterm.Size?
  /// `None` for an ordinary shell tab.
  command : TabCommand?
  /// Display-only pause state reported by `@pty.Router`'s single input writer.
  input_pause : @pty.InputPause?
}

///|
#derive(Eq)
struct State {
  open : Bool
  /// Remember the panel size preference even while hidden.
  maximized : Bool
  tabs : Array[Tab]
  /// The remembered active tab per workspace group, as an association list
  /// (small; a workspace rarely has more than a handful of tabs).
  active : Array[(WorkspaceKey, String)]
  /// The tab previously displayed on screen (`None` while the panel is closed
  /// or no workspace tab is shown). Used to detect conversation switches that
  /// should transfer focus and to tell whether a retired Cloud connection was
  /// on screen when an account is replaced.
  shown : String?
  /// Targeted focus request for a specific tab key.
  focus : FocusRequest?
  next_focus_seq : Int32
  /// Session exits that beat their `terminal_open` reply. The reply is the
  /// first event that identifies the opening tab, so it consumes the entry and
  /// retires that tab instead of reviving an already-dead session.
  exited_before_open : Array[EarlyExit]
  /// Root-owned input snapshot used to retire dead channels. Keeping it
  /// beside the tabs makes input reconciliation a normal state transition.
  live_channels : Array[Connection]
  /// A lost connection had terminals. Warn until new input acknowledges
  /// that recovery creates a fresh shell, without replaying old input.
  interrupted_channels : Array[Connection]
  // A failed handshake, optionally with the server-provided rejection reason.
  cloud_failures : Array[(Connection, String?)]
}

///|
pub fn State::empty() -> State {
  {
    open: false,
    maximized: false,
    tabs: [],
    active: [],
    shown: None,
    focus: None,
    next_focus_seq: 0,
    exited_before_open: [],
    live_channels: [],
    interrupted_channels: [],
    cloud_failures: [],
  }
}

///|
/// Whether the shell grid should reserve the terminal row.
pub fn State::is_open(self : State) -> Bool {
  self.open
}

///|
pub fn State::is_maximized(self : State) -> Bool {
  self.maximized
}

///|
/// The terminal package's view of the active conversation, recomputed per
/// dispatch by the main package (mirrors `@fileeditor.Ctx`).
#derive(Eq)
pub struct Ctx {
  host_name : String?
  /// The owning host's offline status, when it manages its own connection
  /// attempts (SSH can be authenticating, failed, or explicitly cancelled).
  /// None keeps the automatic WebSocket recovery notice for other hosts.
  connection_notice : String?
  /// The host connection that owns every terminal opened from this context.
  channel : Connection
  session : String
  /// `None` until the host has identified this conversation's placement on
  /// the current connection. The value supplies both the registered project
  /// for host resolution and the concrete checkout for readiness checks.
  placement : @interop.CheckoutPlacement?
  dark_mode : Bool
  /// False from the first WebSocket loss until that channel reports ready
  /// again. The old connection's PTYs are already gone, so `sync` must not
  /// create their replacements on the dead transport.
  connected : Bool
}

///|
/// Construct the terminal's read-only view of the active conversation.
pub fn Ctx::Ctx(
  host_name? : String,
  connection_notice? : String,
  channel~ : @interop.ChannelId,
  session~ : String,
  placement~ : @interop.CheckoutPlacement?,
  dark_mode~ : Bool,
  connected~ : Bool,
) -> Ctx {
  {
    channel: Host(channel),
    session,
    placement,
    dark_mode,
    connected,
    host_name,
    connection_notice,
  }
}

///|
pub fn Ctx::cloud(
  account~ : String,
  session~ : String,
  ready~ : Bool,
  epoch~ : Int32,
  dark_mode~ : Bool,
) -> Ctx {
  {
    host_name: Some("Cloud"),
    connection_notice: None,
    channel: Cloud(account~, session~, epoch~),
    session,
    placement: if ready {
      Some(@interop.Scratch(root=None))
    } else {
      None
    },
    dark_mode,
    connected: ready,
  }
}

///|
/// The workspace group the active conversation belongs to, once its placement
/// has loaded. Returning `None` keeps an unresolved worktree conversation out
/// of the project-root group.
fn workspace_key(ctx : Ctx) -> WorkspaceKey? {
  guard ctx.placement is Some(placement) else { return None }
  guard ctx.channel is Host(channel) else {
    return match ctx.channel {
      Cloud(account~, session~, epoch~) =>
        Some(Cloud(account~, session~, epoch~))
      Host(_) => None
    }
  }
  match placement {
    @interop.Scratch(..) => Some(Scratch(channel, ctx.session))
    @interop.WorkspaceRoot(root~) => Some(Project(channel, root))
    @interop.Worktree(project~, name~, ..)
    | @interop.MissingWorktree(project~, name~) =>
      Some(Worktree(channel, project, name))
  }
}

///|
/// The tabs of the active conversation's workspace group, in creation order.
fn State::visible_tabs(self : State, ctx : Ctx) -> Array[Tab] {
  guard ctx.placement is Some(placement) &&
    placement.is_ready() &&
    workspace_key(ctx) is Some(key) else {
    return []
  }
  self.tabs.filter(tab => tab.workspace == key)
}

///|
fn State::active_tab_in(
  self : State,
  group : WorkspaceKey,
  visible : Array[Tab],
) -> Tab? {
  guard !visible.is_empty() else { return None }
  for entry in self.active {
    guard entry.0 == group else { continue }
    if visible.iter().find_first(tab => tab.key == entry.1) is Some(tab) {
      return Some(tab)
    }
  }
  visible.last()
}

///|
/// The tab the panel should show for the active conversation's workspace:
/// the remembered choice while it still exists, else the group's newest tab.
fn State::active_tab(self : State, ctx : Ctx) -> Tab? {
  guard ctx.placement is Some(placement) &&
    placement.is_ready() &&
    workspace_key(ctx) is Some(group) else {
    return None
  }
  self.active_tab_in(group, self.tabs.filter(tab => tab.workspace == group))
}

///|
fn State::tab_by_key(self : State, key : String) -> Tab? {
  self.tabs.iter().find_first(tab => tab.key == key)
}

///|
fn State::tab_by_session(
  self : State,
  channel : Connection,
  id : String,
  transport? : @pty.TransportId,
) -> Tab? {
  self.tabs
  .iter()
  .find_first(tab => {
    tab.phase is Running(session) &&
    session.matches(connection=channel, id~, transport?)
  })
}

///|
/// Replace one tab (matched by key) with an updated copy.
fn State::replace_tab(self : State, updated : Tab) -> State {
  {
    ..self,
    tabs: self.tabs.map(tab => {
      if tab.key == updated.key {
        updated
      } else {
        tab
      }
    }),
  }
}

///|
/// Remember `key` as the workspace group's active tab.
fn State::remember_active(
  self : State,
  group : WorkspaceKey,
  key : String,
) -> State {
  let active = self.active.filter(entry => entry.0 != group)
  active.push((group, key))
  { ..self, active, }
}

///|
/// Whether a `!` command's tab could be opened (`State::run_command`).
pub(all) enum CommandStart {
  CommandStarted(@cmd.Cmd, State)
  /// The conversation's checkout is not known yet — its placement is still
  /// loading, as right after its worktree was created. Worth asking again.
  CommandUnresolved
  /// No terminal can open here: the device is away or the checkout is gone.
  CommandUnavailable
}

///|
/// High-level boundary events emitted by `State::handle` for the root
/// application shell. All internal terminal protocol messages remain opaque.
pub(all) enum Event {
  LinkActivated(url~ : String)
  InputFailed(message~ : String)
  CommandFinished(
    shell~ : String,
    exit_code~ : Int32?,
    output~ : String,
    truncated~ : Bool,
  )
  CommandNotStarted(shell~ : String, message~ : String)
}

///|
enum Msg {
  CloudDisconnected(
    connection~ : Connection,
    authenticated~ : Bool,
    reason~ : String?,
  )
  /// Show/hide the panel (every shell keeps running while hidden).
  ToggleTerminal
  ToggleMaximized
  /// `terminal_exit` event: the shell ended, so its tab retires.
  SessionExited(
    channel~ : Connection,
    transport~ : @pty.TransportId?,
    id~ : String,
    code~ : Int32,
  )
  /// Open one more terminal in the active conversation's workspace.
  NewTerminal
  /// Close the focused workspace's active terminal, as its close button does.
  CloseActiveTerminal
  TabSelected(key~ : String)
  /// Close a tab: its shell is torn down, its emulator disposed.
  TabClosed(key~ : String)
  /// The tab's emulator is mounted, fitted, and reports its grid size.
  EmulatorReady(key~ : String, cols~ : Int32, rows~ : Int32)
  /// `terminal_open` replied for the tab with a bound `@pty.Session`.
  Opened(key~ : String, session~ : @pty.Session)
  OpenFailed(key~ : String, message~ : String, uncertain~ : Bool)
  /// `@pty.Router`'s single input writer hit a write failure, connection loss,
  /// or buffer overflow and paused input for `key`. `session_id` is `None` for
  /// a pre-open buffer overflow and `Some(id)` once running.
  InputPaused(
    key~ : String,
    session_id~ : String?,
    failure~ : @pty.InputWriteFailure,
  )
  /// One-shot notice emitted when a running tab accepts fresh input after a
  /// connection interruption, clearing the reconnected banner.
  InputAccepted(connection~ : Connection)
  /// One tab's emulator re-fit to a new grid size.
  ViewportResized(key~ : String, cols~ : Int32, rows~ : Int32)
  /// Outbound boundary event surfaced to the root shell via `State::handle`.
  Notify(Event)
  /// A link inside tab `key` was activated; fenced to the active tab in
  /// `State::handle` before emitting `LinkActivated`.
  LinkClicked(key~ : String, url~ : String)
  /// Open the panel on the tab running `!` command `shell`.
  RevealCommand(shell~ : String)
}

///|
pub fn Msg::toggle() -> Msg {
  ToggleTerminal
}

///|
pub fn Msg::toggle_maximized() -> Msg {
  ToggleMaximized
}

///|
pub fn Msg::close_active() -> Msg {
  CloseActiveTerminal
}

///|
pub fn Msg::reveal_command(shell~ : String) -> Msg {
  RevealCommand(shell~)
}

///|
pub fn Msg::session_exited(
  channel~ : Connection,
  id~ : String,
  code~ : Int32,
) -> Msg {
  SessionExited(channel~, transport=None, id~, code~)
}

///|
pub fn Msg::is_toggle(self : Msg) -> Bool {
  self is ToggleTerminal
}

///|
/// Whether `self` can activate a terminal hyperlink (which may synchronously
/// open a Cloud workspace file in the editor panel).
pub fn Msg::is_link_activation(self : Msg) -> Bool {
  self is (LinkClicked(..) | Notify(LinkActivated(..)))
}

///|
/// Whether `self` requests opening or allocating a terminal tab (clicking `+`
/// or toggling the panel open from a closed state).
pub fn Msg::requests_open(self : Msg, currently_open~ : Bool) -> Bool {
  self is NewTerminal || (self is ToggleTerminal && !currently_open)
}
