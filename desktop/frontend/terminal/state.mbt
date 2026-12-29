// The terminal component's state machine: a set of terminal tabs, each
// backed by one PTY session on the host and one emulator instance in the
// DOM (see host.mbt). Tabs are grouped by device channel and workspace — the
// surface shows only the active conversation's group, and every group's shells
// stay alive while the user looks elsewhere.

///|
/// Default application font-size scale (in base px) matching `tokens.css`.
const DefaultFontScale : Int32 = 15

///|
/// Controlled panel visibility state owned by the application root.
#derive(Eq, @debug.Debug)
pub(all) struct PanelState {
  open : Bool
  /// Remember the panel size preference even while hidden.
  maximized : Bool
}

///|
pub fn PanelState::closed() -> PanelState {
  { open: false, maximized: false, }
}

///|
/// Semantic panel actions emitted from the terminal surface to the application
/// root. Root derives the next `PanelState` from its latest state rather than
/// accepting a stale snapshot.
#derive(Eq, @debug.Debug)
pub(all) enum PanelAction {
  ToggleMaximized
  Hide
  CloseLastTab(op_seq~ : Int32)
}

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
/// Tombstone recorded while the component waits for the application root to
/// accept a `CloseLastTab(op_seq~)` request. Prevents an intervening `Sync`
/// from auto-spawning a replacement shell for the same workspace group before
/// root sets `panel.open = false`.
#derive(Eq)
priv struct ClosingPanel {
  group : WorkspaceKey
  op_seq : Int32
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
/// Component-local terminal state owned inside `@terminal.view`.
#derive(Eq)
priv struct State {
  tabs : Array[Tab]
  /// The remembered active tab per workspace group, as an association list
  /// (small; a workspace rarely has more than a handful of tabs).
  active : Array[(WorkspaceKey, String)]
  /// The tab previously displayed on screen (`None` while the panel is closed
  /// or no workspace tab is shown). Used to detect conversation switches that
  /// should transfer focus.
  shown : String?
  /// Targeted focus request for a specific tab key.
  focus : FocusRequest?
  next_focus_seq : Int32
  /// Last `panel_op_seq` observed while `open == true`, ensuring same-frame
  /// close+reopen still re-focuses the active tab.
  last_open_seq : Int32
  /// Pending last-tab close request awaiting root confirmation.
  closing_panel : ClosingPanel?
  /// Session exits that beat their `terminal_open` reply. The reply is the
  /// first event that identifies the opening tab, so it consumes the entry and
  /// retires that tab instead of reviving an already-dead session.
  exited_before_open : Array[EarlyExit]
  /// A lost connection had terminals. Warn until new input acknowledges
  /// that recovery creates a fresh shell, without replaying old input.
  interrupted_channels : Array[Connection]
  // A failed handshake, optionally with the server-provided rejection reason.
  cloud_failures : Array[(Connection, String?)]
}

///|
fn State::empty() -> State {
  {
    tabs: [],
    active: [],
    shown: None,
    focus: None,
    next_focus_seq: 0,
    last_open_seq: -1,
    closing_panel: None,
    exited_before_open: [],
    interrupted_channels: [],
    cloud_failures: [],
  }
}

///|
/// The terminal component's read-only view of one conversation/workspace
/// target (no visual theme fields).
#derive(Eq)
pub struct Target {
  host_name : String?
  /// The owning host's offline status, when it manages its own connection
  /// attempts (SSH can be authenticating, failed, or explicitly cancelled).
  /// None keeps the automatic WebSocket recovery notice for other hosts.
  connection_notice : String?
  /// The host connection that owns every terminal opened from this target.
  channel : Connection
  session : String
  /// `None` until the host has identified this conversation's placement on
  /// the current connection. The value supplies both the registered project
  /// for host resolution and the concrete checkout for readiness checks.
  placement : @interop.CheckoutPlacement?
  /// False from the first WebSocket loss until that channel reports ready
  /// again. The old connection's PTYs are already gone, so `sync` must not
  /// create their replacements on the dead transport.
  connected : Bool
}

///|
/// Construct the terminal's read-only view of a Host conversation target.
pub fn Target::Target(
  host_name? : String,
  connection_notice? : String,
  channel~ : @interop.ChannelId,
  session~ : String,
  placement~ : @interop.CheckoutPlacement?,
  connected~ : Bool,
) -> Target {
  {
    channel: Host(channel),
    session,
    placement,
    connected,
    host_name,
    connection_notice,
  }
}

///|
pub fn Target::cloud(
  account~ : String,
  session~ : String,
  ready~ : Bool,
  epoch~ : Int32,
) -> Target {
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
    connected: ready,
  }
}

///|
/// Whether two targets share the same terminal workspace tab group.
pub fn Target::same_workspace(self : Target, other : Target) -> Bool {
  workspace_key(self) == workspace_key(other)
}

///|
/// Synchronous readiness check for launching a `!` command on `Target`,
/// independent of internal terminal tabs.
#derive(Eq, @debug.Debug)
pub(all) enum TargetReadiness {
  Ready
  /// The conversation's checkout is not known yet — its placement is still
  /// loading, as right after its worktree was created. Worth asking again.
  Unresolved
  /// No terminal can open here: the device is away or the checkout is gone.
  Unavailable
}

///|
/// Whether this target has a concrete workspace directory the terminal can
/// open in. Cloud terminals own their remote workspace once ready; Host
/// terminals require a resolved checkout directory so standalone drafts whose
/// folder has not been allocated yet cannot open a PTY.
pub fn Target::has_workspace(self : Target) -> Bool {
  match (self.channel, self.placement) {
    (Cloud(..), Some(placement)) => placement.is_ready()
    (Host(_), Some(placement)) =>
      placement.is_ready() && placement.checkout_root() is Some(_)
    (_, None) => false
  }
}

///|
/// Whether this target is a Host standalone conversation whose working
/// directory has not been allocated yet (for example a fresh no-project draft
/// or an imported standalone chat before its first turn).
pub fn Target::needs_workspace_directory(self : Target) -> Bool {
  self.channel is Host(_) && self.placement is Some(@interop.Scratch(root=None))
}

///|
pub fn Target::readiness(self : Target) -> TargetReadiness {
  guard self.connected else { return Unavailable }
  guard self.placement is Some(_) else { return Unresolved }
  if self.has_workspace() && workspace_key(self) is Some(_) {
    Ready
  } else {
    Unavailable
  }
}

///|
/// Reactive props passed from the application root into `@terminal.view`.
/// `dark_mode` and `font_scale` are visual-only and excluded from `Sync`
/// coordination.
#derive(Eq)
struct Props {
  panel : PanelState
  panel_op_seq : Int32
  target : Target
  dark_mode : Bool
  /// Application base font size in pixels, used as a reactive invalidation key
  /// for re-reading `--font-size-sm` from CSSOM inside `@xterm.view`.
  font_scale : Int32
}

///|
pub fn Props::Props(
  panel~ : PanelState,
  panel_op_seq~ : Int32,
  target~ : Target,
  dark_mode~ : Bool,
  font_scale~ : Int32 = DefaultFontScale,
) -> Props {
  { panel, panel_op_seq, target, dark_mode, font_scale, }
}

///|
/// Coordination-only projection of `Props` (excludes `maximized`, `dark_mode`,
/// and `font_scale` so pure visual changes never trigger `Sync`).
#derive(Eq)
priv struct SyncProps {
  open : Bool
  panel_op_seq : Int32
  target : Target
}

///|
fn Props::sync_props(self : Props) -> SyncProps {
  {
    open: self.panel.open,
    panel_op_seq: self.panel_op_seq,
    target: self.target,
  }
}

///|
/// The workspace group the active conversation belongs to, once its placement
/// has loaded. Returning `None` keeps an unresolved worktree conversation out
/// of the project-root group.
fn workspace_key(target : Target) -> WorkspaceKey? {
  guard target.placement is Some(placement) else { return None }
  guard target.channel is Host(channel) else {
    return match target.channel {
      Cloud(account~, session~, epoch~) =>
        Some(Cloud(account~, session~, epoch~))
      Host(_) => None
    }
  }
  match placement {
    @interop.Scratch(..) => Some(Scratch(channel, target.session))
    @interop.WorkspaceRoot(root~) => Some(Project(channel, root))
    @interop.Worktree(project~, name~, ..)
    | @interop.MissingWorktree(project~, name~) =>
      Some(Worktree(channel, project, name))
  }
}

///|
/// The tabs of the active conversation's workspace group, in creation order.
fn State::visible_tabs(self : State, target : Target) -> Array[Tab] {
  guard target.has_workspace() && workspace_key(target) is Some(key) else {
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
fn State::active_tab(self : State, target : Target) -> Tab? {
  guard target.has_workspace() && workspace_key(target) is Some(group) else {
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
/// Discrete cross-component command dispatched from the application root into
/// `@terminal.Controller`.
#derive(Eq)
struct Command {
  kind : CommandKind
}

///|
#derive(Eq)
priv enum CommandKind {
  SyncNow
  RunCommand(
    target~ : Target,
    shell~ : String,
    command~ : String,
    on_screen~ : Bool,
  )
  RevealCommand(shell~ : String)
  CloseActive
  SessionExited(channel~ : Connection, id~ : String, code~ : Int32)
  DisconnectHost(channel~ : @interop.ChannelId)
  DisconnectCloudAccount(account~ : String, epoch~ : Int32)
  RetireSession(channel~ : @interop.ChannelId, session~ : String)
}

///|
/// Request immediate idempotent coordination against the latest `SyncProps`
/// before the next animation frame paints (for example when opening the panel).
pub fn Command::sync() -> Command {
  { kind: SyncNow, }
}

///|
pub fn Command::run_command(
  target~ : Target,
  shell~ : String,
  command~ : String,
  on_screen~ : Bool = true,
) -> Command {
  { kind: RunCommand(target~, shell~, command~, on_screen~), }
}

///|
pub fn Command::reveal_command(shell~ : String) -> Command {
  { kind: RevealCommand(shell~), }
}

///|
pub fn Command::close_active() -> Command {
  { kind: CloseActive, }
}

///|
pub fn Command::session_exited(
  channel~ : Connection,
  id~ : String,
  code~ : Int32,
) -> Command {
  { kind: SessionExited(channel~, id~, code~), }
}

///|
pub fn Command::disconnect_host(channel~ : @interop.ChannelId) -> Command {
  { kind: DisconnectHost(channel~), }
}

///|
pub fn Command::disconnect_cloud_account(
  account~ : String,
  epoch~ : Int32,
) -> Command {
  { kind: DisconnectCloudAccount(account~, epoch~), }
}

///|
pub fn Command::retire_session(
  channel~ : @interop.ChannelId,
  session~ : String,
) -> Command {
  { kind: RetireSession(channel~, session~), }
}

///|
priv struct Callbacks {
  on_panel_action : (PanelAction) -> @cmd.Cmd
  on_command_not_started : (String, String) -> @cmd.Cmd
  on_command_finished : (String, Int32?, String, Bool) -> @cmd.Cmd
  on_link : (String) -> @cmd.Cmd
  on_input_failed : (String) -> @cmd.Cmd
}

///|
priv enum Msg {
  /// Discrete command delivered from the application root via `Controller`.
  External(Command)
  CloudDisconnected(
    connection~ : Connection,
    authenticated~ : Bool,
    reason~ : String?,
  )
  /// `terminal_exit` event from Cloud WebSocket: the shell ended, so its tab retires.
  SessionExited(
    channel~ : Connection,
    transport~ : @pty.TransportId?,
    id~ : String,
    code~ : Int32,
  )
  /// Open one more terminal in the active conversation's workspace.
  NewTerminal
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
  /// Command tab output snapshot finished and is ready to report to root.
  CommandFinished(
    shell~ : String,
    exit_code~ : Int32?,
    output~ : String,
    truncated~ : Bool,
  )
  /// Command failed before starting on the host/Cloud PTY.
  CommandNotStarted(shell~ : String, message~ : String)
  /// PTY input failed and should be surfaced to the user.
  InputFailed(message~ : String)
}
