///|
using @engine_session {type CompactionPhase, type GoalCommand, type GoalRequest}

///|
/// Read model names at storage and protocol boundaries. Unsupported names use
/// the caller's existing absent-value handling.
fn parse_engine_model(value : StringView) -> @deepseek.Model? {
  Some(@deepseek.Model::parse(value.trim().to_owned())) catch {
    _ => None
  }
}

///|
/// The product-facing model name shown on the composer chip.
fn @deepseek.Model::label(self : @deepseek.Model) -> String {
  match self {
    Deepseek(V4Pro) => "DeepSeek Pro"
    Deepseek(V4Flash) => "DeepSeek Flash"
    Glm(G53) => "GLM 5.3"
    Glm(G53Flash) => "GLM 5.3 Flash"
    Kimi(_) | Custom(_, ..) => self.to_string()
  }
}

///|
/// Whether this Desktop model exposes the no/high/max reasoning selector.
fn @deepseek.Model::supports_reasoning(self : @deepseek.Model) -> Bool {
  match self {
    Deepseek(_) | Glm(_) => true
    // A user entry's own flag decides whether its reasoning control shows;
    // the model alone cannot answer for an endpoint this build never saw.
    Kimi(_) | Custom(_, ..) => false
  }
}

///|
fn @protocol.Thinking::label(
  self : @protocol.Thinking,
  locale~ : @i18n.Locale = English,
) -> String {
  match (locale, self) {
    (SimplifiedChinese, ThinkingOff) => "关闭"
    (TraditionalChinese, ThinkingOff) => "關閉"
    (Japanese, ThinkingOff) => "オフ"
    (SimplifiedChinese, ThinkingHigh) => "高"
    (TraditionalChinese, ThinkingHigh) => "高"
    (Japanese, ThinkingHigh) => "高"
    (SimplifiedChinese, ThinkingMax) => "最高"
    (TraditionalChinese, ThinkingMax) => "最高"
    (Japanese, ThinkingMax) => "最大"
    (English, ThinkingOff) => "Off"
    (Spanish, ThinkingOff) => "Desactivado"
    (English, ThinkingHigh) => "High"
    (Spanish, ThinkingHigh) => "Alto"
    (English, ThinkingMax) => "Max"
    (Spanish, ThinkingMax) => "Máximo"
  }
}

///|
/// GLM cannot turn thinking off: the shared lowest wire choice becomes its
/// `low` effort, so the chip must not promise an unavailable Off state.
fn @protocol.Thinking::label_for_model(
  self : @protocol.Thinking,
  model : @deepseek.Model,
  locale~ : @i18n.Locale = English,
) -> String {
  if model is Glm(_) && self is ThinkingOff {
    match locale {
      SimplifiedChinese => "低"
      TraditionalChinese => "低"
      Japanese => "低"
      English => "Low"
      Spanish => "Bajo"
    }
  } else {
    self.label(locale~)
  }
}

///|
/// Encode a reasoning setting only for models that advertise it in this UI.
/// Kimi keeps the field absent, matching the hidden selector.
fn @deepseek.Model::thinking(
  self : @deepseek.Model,
  reasoning : @protocol.Thinking,
) -> @protocol.Thinking? {
  if self.supports_reasoning() {
    Some(reasoning)
  } else {
    None
  }
}

///|
/// A conversation's identity in page-local storage. `ConversationKey` is a
/// frontend value that deliberately never crosses a boundary, so persistence
/// spells the same identity out itself: the channel's stable URI authority
/// joined to the session id, which keeps two hosts' identical session ids
/// apart.
fn conversation_storage_key(
  channel : @interop.ChannelId,
  session : String,
) -> String {
  "\{channel.uri_authority()}/\{session}"
}

///|
test "engine models round-trip their wire names" {
  assert_true(parse_engine_model("deepseek-v4-pro") is Some(Deepseek(V4Pro)))
  inspect(
    parse_engine_model("deepseek-flash").unwrap().to_string(),
    content="deepseek-flash",
  )
  // The retired name reads as the same tier, so a stored preference keeps
  // selecting the flash model — and is re-registered under the canonical
  // wire name the next time it is saved.
  inspect(
    parse_engine_model("deepseek-v4-flash").unwrap().to_string(),
    content="deepseek-flash",
  )
  inspect(
    parse_engine_model("glm-5.3-flash").unwrap().to_string(),
    content="glm-5.3-flash",
  )
  assert_true(parse_engine_model("glm-5.3") is Some(Glm(G53)))
  assert_true(@deepseek.Model::Glm(G53Flash).supports_reasoning())
  assert_true(@deepseek.Model::Deepseek(V4Flash).supports_reasoning())
  // A name this build does not know is a user's own model, not a bad value:
  // the id survives the round trip so the run can send it.
  assert_true(
    parse_engine_model(" custom-model ")
    is Some(@deepseek.Custom("custom-model", ..)),
  )
  // A blank name has no endpoint that could serve it.
  assert_true(parse_engine_model("  ") is None)
}

///|
/// Viewports at most this wide (CSS pixels) get the narrow layout. Must
/// match the `@media (max-width: …)` breakpoint in index.html.
const NarrowBreakpoint : Int32 = 760

///|
const DefaultMaxSteps : String = "1000"

///|
const TranscriptRefreshFailedNotice : String = "Transcript refresh failed repeatedly. New commits are buffered; reopen the conversation or wait for the next update to retry."

///|
/// The report for steering input that never reached the turn — whether the
/// engine rejected it (it raced the turn's end through the pipes) or the run
/// died with it unsettled. Either way the text must not vanish silently, and
/// it does not: the refusal puts it back in the composer.
const SteerDroppedNotice : String = "Input was not delivered (the task ended as you sent it) — it is back in the composer."

///|
const NotificationCornerStorageKey : String = "openseek.notification_corner"

///|
/// Where the editor panel's file tree docks (bottom panel / right sidebar).
const TreeLayoutStorageKey : String = "openseek.tree_layout"

///|
const WorkSidebarLayoutStorageKey : String = "openseek.work_sidebar_layout"

///|
/// The page-local appearance override. An absent value keeps following the
/// host color scheme until the user chooses a theme in Settings.
const ThemeStorageKey : String = "openseek.theme"

///|
const FpsOverlayStorageKey : String = "openseek.fps_overlay"

///|
const MinimalTranscriptStorageKey : String = "openseek.minimal_transcript"

///|
/// Per-Cloud-session monotonic turn watermark (`seen_tasks` + `finished_tasks`
/// of the latest turn page) plus exact follow-up request binding for
/// unknown-task settlements. Immune to paged `OlderLoaded` prepends,
/// Minimal/Detail toggles, mid-turn disk caches, and stale mid-turn GETs.
#derive(Eq)
priv struct CloudExcerptWatermark {
  seen_tasks : Array[String]
  finished_tasks : Array[String]
  max_seq : Int32
  absorb_request : Int32?
}

///|
/// Whether the conversation overview is on screen, kept across launches.
const OverviewStorageKey : String = "openseek.overview_open"

///|
/// Whether the one-time privacy notice for the MoonBit 365 API provider has
/// been dismissed on this browser profile.
const MoonBit365PrivacyNoticeDismissedStorageKey : String = "openseek.moonbit365_privacy_notice_dismissed"

///|
/// The page-local type scale shared by the app chrome, editor, and terminal.
const AppFontSizeStorageKey : String = "openseek.font_size"

///|
/// The tier new conversations are born with — the last one picked while
/// composing a new chat, and the fallback for a stored session that recorded
/// no model.
const ModelStorageKey : String = "openseek.model"

///|
/// The agent the next "New chat" starts with — whichever provider group the
/// unified model chip was last picked from.
const AgentStorageKey : String = "openseek.agent"

///|
/// The OpenSeek reasoning choice used by the next start, compaction, or goal
/// request.
const OpenSeekReasoningStorageKey : String = "openseek.reasoning_effort"

///|
/// GLM has forced thinking, so its lightweight default and later choices are
/// kept apart from DeepSeek's reasoning preference. A user who wants Max for
/// DeepSeek should not inherit it merely by switching the endpoint to GLM.
const GlmReasoningStorageKey : String = "openseek.glm_reasoning_effort"

///|
/// OpenAI OAuth models advertise their own per-model reasoning levels (e.g.
/// `low`, `medium`, `high`, `xhigh`, `max`, `ultra`) and defaults, so their
/// preference is stored separately from DeepSeek/GLM's 3-tier Thinking setting.
const OpenAIOAuthReasoningStorageKey : String = "openseek.openai_oauth_reasoning_effort"

///|
/// Browser Cloud preferences must not replace any connected host's settings.
const CloudFollowupBehaviorStorageKey : String = "openseek.cloud_followup_behavior"

///|
/// Non-default local conversation approval modes, newest first. Older values
/// contain only the keys of conversations set to ask.
const ConversationApprovalsStorageKey : String = "openseek.conversation_asks"

///|
/// How many conversations retain a non-default approval mode.
/// Conversations are unbounded and this is one localStorage value, so the
/// list is capped; past the cap the least recently chosen conversation
/// forgets and is auto-reviewed, exactly like one the user never set to ask.
const ConversationApprovalsLimit : Int32 = 200

///|
/// Sidebar projects explicitly folded by the user, newest first, keyed by
/// `@project.Id::key()`. Capped so detached or remote projects never grow
/// browser storage without bound.
const FoldedProjectsStorageKey : String = "openseek.folded_projects"

///|
const FoldedProjectsLimit : Int32 = 256

///|
/// Sidebar conversations pinned to the top of their list, newest pin first.
/// Stored as `@conversation.Id::key()` strings so local, remote SSH, and Cloud
/// conversations stay cleanly separated in one page-local preference.
const PinnedConversationsStorageKey : String = "openseek.pinned_conversations"

///|
/// Cap persisted pinned conversation keys so one localStorage value stays
/// bounded over time, matching `ConversationApprovalsLimit`.
const PinnedConversationsLimit : Int32 = 200

///|
/// The app's appearance choice. System preference is tracked separately on
/// the model so this enum always describes exactly what Settings displays.
#derive(Eq)
priv enum Theme {
  System
  Light
  Dark
}

///|
fn Theme::is_dark(self : Theme, system_dark : Bool) -> Bool {
  match self {
    System => system_dark
    Light => false
    Dark => true
  }
}

///|
/// Unknown or absent stored values deliberately retain the current selection,
/// so old/corrupt page storage cannot force an arbitrary palette.
fn Theme::parse(value : String, fallback : Theme) -> Theme {
  match value {
    "system" => System
    "light" => Light
    "dark" => Dark
    _ => fallback
  }
}

///|
fn Theme::wire(self : Theme) -> String {
  match self {
    System => "system"
    Light => "light"
    Dark => "dark"
  }
}

///|
#derive(Eq, Debug)
priv struct AppFontSize(Int32)

///|
const AppFontSizeMinPixels : Int32 = 12

///|
/// Keep in sync with `--font-size-base` in `desktop/styles/tokens.css`.
const AppFontSizeDefaultPixels : Int32 = 15

///|
const AppFontSizeMaxPixels : Int32 = 22

///|
fn AppFontSize::parse(value : String) -> AppFontSize? {
  let pixels = @string.parse_int(value) catch { _ => return None }
  if pixels >= AppFontSizeMinPixels && pixels <= AppFontSizeMaxPixels {
    Some(AppFontSize(pixels))
  } else {
    None
  }
}

///|
fn AppFontSize::wire(self : AppFontSize) -> String {
  let AppFontSize(pixels) = self
  pixels.to_string()
}

///|
fn AppFontSize::base_pixels(self : AppFontSize) -> Int32 {
  let AppFontSize(pixels) = self
  pixels
}

///|
/// Which chat-completions endpoint the engine talks to. `Deepseek` is the
/// official endpoint and needs the user's own key; `MoonBit365` proxies
/// DeepSeek requests through the signed-in MoonBit 365 account; `OpenRouter`
/// uses its fixed endpoint and independent credentials; `Custom` accepts any
/// other OpenAI-compatible endpoint, whose key is optional.
/// The setting (and its credentials) live on the host; this mirror is what
/// `settings.get`/`set` replies and the `settings.changed` broadcast last
/// reported.
#derive(Eq, Compare)
priv enum ApiProvider {
  Deepseek
  MoonBit365
  OpenAIOAuth
  Glm
  OpenRouter
  Custom
}

///|
#derive(Eq)
priv enum FollowupBehavior {
  FollowupSteer
  FollowupQueue
}

///|
fn FollowupBehavior::parse(value : String) -> FollowupBehavior {
  if value == "queue" {
    FollowupQueue
  } else {
    FollowupSteer
  }
}

///|
fn FollowupBehavior::wire(self : FollowupBehavior) -> String {
  match self {
    FollowupSteer => "steer"
    FollowupQueue => "queue"
  }
}

///|
/// Lifecycle of the one-time composer privacy notice for the MoonBit 365
/// provider. Stays `Pending` until localStorage is read on boot so a previously
/// dismissed notice cannot flash on reload.
#derive(Eq)
priv enum MoonBit365PrivacyNoticeState {
  Pending
  Shown
  Dismissed
}

///|
fn ApiProvider::wire(self : ApiProvider) -> String {
  match self {
    Deepseek => "deepseek"
    MoonBit365 => "moonbit365"
    OpenAIOAuth => "openai_oauth"
    Glm => "glm"
    OpenRouter => "openrouter"
    Custom => "custom"
  }
}

///|
/// Unknown stored values fall back to the default provider, so a downgrade
/// (or a corrupted store) degrades to the BYOK default instead of wedging
/// the app.
fn ApiProvider::parse(value : String) -> ApiProvider {
  match value.trim() {
    "deepseek" => Deepseek
    "moonbit365" => MoonBit365
    "openai_oauth" | "openai-oauth" => OpenAIOAuth
    "glm" => Glm
    "openrouter" => OpenRouter
    "custom" => Custom
    _ => Deepseek
  }
}

///|
/// The model a fresh conversation starts from when the selected provider and
/// the page's last model choice belong to different known model families.
fn ApiProvider::default_model(self : ApiProvider) -> @deepseek.Model {
  match self {
    Deepseek | MoonBit365 | OpenAIOAuth | OpenRouter | Custom =>
      Deepseek(V4Flash)
    Glm => Glm(G53)
  }
}

///|
/// Whether a model belongs to the selected provider's family — the rule a fresh
/// chat is aligned by, not the rule that says a model can run (see
/// `Model::model_availability`). An entry names its own endpoint, so it belongs
/// to the custom provider alone; a tier this build ships belongs to the family
/// that serves it. Kimi retains its existing endpoint selection.
fn @deepseek.Model::matches_provider(
  self : @deepseek.Model,
  provider : ApiProvider,
) -> Bool {
  match (provider, self) {
    (Custom | OpenAIOAuth, Custom(_)) => true
    (_, Kimi(_)) => true
    (Deepseek | MoonBit365 | OpenRouter, Deepseek(_)) | (Glm, Glm(_)) => true
    _ => false
  }
}

///|
fn provider_default_model_for(
  provider : ApiProvider,
  models : Array[@protocol.CustomModel],
  openai_models~ : Array[@protocol.OpenAIOAuthModelInfo] = [],
) -> @deepseek.Model {
  match provider {
    Custom =>
      match models {
        [first, ..] => custom_model_engine_model(first)
        [] => provider.default_model()
      }
    OpenAIOAuth =>
      match openai_models {
        [first, ..] => openai_oauth_engine_model(first)
        [] => provider.default_model()
      }
    _ => provider.default_model()
  }
}

///|
/// The run lifecycle of one conversation, as a single value: the old
/// `running`/`active_run_id`/`status` trio encoded the same facts three ways
/// and let them drift ("running with no id yet" was Starting only by
/// convention; a status of Running with the flag down was expressible).
/// Every gate reads this one field, so a phase the model forgot to track
/// cannot exist.
#derive(Eq)
priv enum RunPhase {
  // Between runs; `ended` remembers how the last one closed (`None` before
  // the first run of this app-lifetime).
  NoRun(ended~ : RunEnd?)
  // Send accepted: this exact submission's start op is in flight and no run
  // id exists yet. Keeping the id in the phase prevents an older reconnect
  // snapshot from adjudicating a newer start merely because both were once
  // in flight.
  Starting(submission_id~ : String)
  // The host's `started` event opened run `run_id`.
  Open(run_id~ : String, stage~ : TurnStage)
}

///|
/// How far an open turn has progressed — one axis, like the old status
/// column: a Stop overwrites the step display with "Cancelling" and stays
/// there (steering a dying turn is refused, so a later step must not flip
/// the gate back open).
#derive(Eq)
priv enum TurnStage {
  // `started` arrived, no step event yet.
  Opened
  // The engine's latest 1-based step counter (`None` from engines that do
  // not number their steps).
  AtStep(Int32?)
  // A Stop was sent and the engine has not yet honored it.
  Cancelling
}

///|
/// How a finished run closed, kept for the topbar/sidebar after the run
/// phase returns to `NoRun`.
#derive(Eq)
priv enum RunEnd {
  RunFailed
  RunErrored
  RunFinished(RunOutcome)
}

///|
/// One run identity returned by an `agent.runs` snapshot. The whole snapshot
/// crosses into `update` as one generation-tagged message, so a reply from an
/// older connection cannot replay any of these starts into a newer model.
priv struct RecoveredRun {
  run_id : String
  session : String
  model : @deepseek.Model
  max_steps : Int32
  session_root : @common.Uri?
  submission_id : String?
}

///|
/// One completed lifecycle returned by `agent.runs` for an exact owner the
/// reconnecting page named. These rows are process-lifetime host evidence,
/// not a history feed: selector matching below prevents an old completion
/// from settling a newer run that reused the same conversation UI.
priv struct RecoveredSettlement {
  run_id : String
  session : String
  submission_id : String?
  status : String
}

///|
/// One standing permission question, routed back to its conversation. The
/// question itself is the same value the live event produces; only the session
/// it belongs to has to travel beside it, since `PendingApproval` lives inside
/// a conversation and does not name one.
#derive(Eq)
priv struct RecoveredApproval {
  session : String
  approval : PendingApproval
}

///|
/// The exact per-session lifecycle state at the instant an `agent.runs`
/// request starts. An unversioned positive row is safe to replay only while
/// the session still has this state; a live Started or Finished received
/// meanwhile takes precedence over the older snapshot.
priv enum RunSnapshotState {
  SnapshotIdle(last_run_id~ : String?)
  SnapshotStarting(submission_id~ : String)
  SnapshotOpen(run_id~ : String)
}

///|
priv struct RunSnapshotFrontier {
  session : String
  state : RunSnapshotState
  // Initial prompts whose start transport failed before a run id came back.
  // Their submission id is still an exact owner and must survive the
  // lifecycle's transition to SnapshotIdle for reconnect settlement lookup.
  initial_ids : Array[String]
}

///|
/// How a recovered settlement matched the request-time owner: by the run it
/// names, or by the submission of a prompt still in flight when the request
/// began.
priv enum SettlementFrontierMatch {
  SettlementByRun
  SettlementBySubmission(String)
}

///|
/// Host requests need a URI even for standalone conversations. Keep that
/// transport address alongside the same location used for Cloud sessions.
#derive(Eq, Debug)
priv struct HostCheckout {
  store : @common.Uri
  location : @interop.SessionLocation
}

///|
fn project_checkout(store : @common.Uri) -> HostCheckout {
  {
    store,
    location: @interop.Destination::ExistingProject(
      @workspace_types.ProjectId(store.path),
    ).initial_location(),
  }
}

///|
fn worktree_checkout(store : @common.Uri, name : String) -> HostCheckout {
  {
    store,
    location: Known(
      Worktree(
        @workspace_types.ProjectId(store.path),
        @workspace_types.WorktreeId(name),
      ),
    ),
  }
}

///|
/// Which durable twin owns the transcript currently represented here.
/// Archived records may be displayed, but actions that append to a record
/// must reject `ArchivedRecord` in update even when no composer is rendered.
#derive(Eq)
priv enum ConversationRecord {
  LiveRecord
  ArchivedRecord
}

///|
fn DeviceState::initial_checkout(
  self : DeviceState,
  store : @common.Uri,
) -> HostCheckout {
  if self.is_independent_store(store) {
    { store, location: @interop.Destination::Independent.initial_location(), }
  } else {
    project_checkout(store)
  }
}

///|
fn Model::host_location(
  self : Model,
  channel : @interop.ChannelId,
  session : String,
  store : @common.Uri,
  open : Conversation?,
) -> @interop.SessionLocation {
  if open is Some(conv) &&
    conv.store() == store &&
    !(conv.checkout.location is Known(Project(_))) {
    return conv.checkout.location
  }
  match self.device_state(channel) {
    Some(dev) => dev.conversation_checkout(store, session).location
    None => project_checkout(store).location
  }
}

///|
/// Indexed equivalent of `Model::host_location` for bulk sidebar row building.
/// Uses a prebuilt `(store, session) -> worktree_name` map instead of scanning
/// `dev.workspaces` and `group.rows` for every session.
fn host_location_indexed(
  dev : DeviceState,
  worktree_names : Map[(@common.Uri, String), String],
  session : String,
  store : @common.Uri,
  open : Conversation?,
) -> @interop.SessionLocation {
  if open is Some(conv) &&
    conv.store() == store &&
    !(conv.checkout.location is Known(Project(_))) {
    return conv.checkout.location
  }
  if dev.is_independent_store(store) {
    @interop.Destination::Independent.initial_location()
  } else if worktree_names.get((store, session)) is Some(name) {
    worktree_checkout(store, name).location
  } else {
    project_checkout(store).location
  }
}

///|
/// Resolve the selected or listed conversation on its own host. A host
/// list can name a store before the transcript has been opened. A fresh
/// binding can also arrive before the registry update that confirms it.
fn Model::conversation_location(
  self : Model,
  owner : @interop.ConversationIdentity,
  store? : @common.Uri,
) -> @interop.SessionLocation? {
  match owner {
    Host(key) => {
      let open = self.find_conversation(key.channel, key.session)
      guard (match store {
          Some(_) => store
          None => open.map(conv => conv.store())
        })
        is Some(root) else {
        return None
      }
      Some(self.host_location(key.channel, key.session, root, open))
    }
    Cloud(account~, session~) =>
      self.cloud_session(account, session).map(row => row.location)
  }
}

///|
/// A selection can precede its transcript. Resolve it by account or device
/// and store, including while loading history or showing a retry screen.
fn Model::selected_location(self : Model) -> @interop.SessionLocation? {
  if self.cloud_identity() is Some(owner) {
    return self.conversation_location(owner)
  }
  self
  .conversation_selection()
  .bind(row => {
    self.conversation_location(
      Host({ channel: row.channel, session: row.session, }),
      store=row.workspace,
    )
  })
}

///|
fn Model::current_destination(
  self : Model,
  cloud~ : Bool,
) -> @interop.Destination? {
  if cloud && self.cloud_identity() is None {
    return Some(self.cloud.draft_destination())
  }
  self.selected_location().bind(location => location.destination())
}

///|
/// A provider retry the engine announced for the open step: the attempt about
/// to be made, out of the client's budget, and why the last one failed.
#derive(Eq)
priv struct RetryNotice {
  attempt : Int32
  max_attempts : Int32
  reason : String
}

///|
/// Everything that belongs to one turn and to nothing outside it.
///
/// It is replaced wholesale when a run opens, so a fragment or token count
/// left by the previous turn cannot survive into this one by being forgotten -
/// the reset is one assignment rather than three. Only the `agent.*` lifecycle
/// and stream events write it. Durable commits are deliberately not allowed to
/// mutate it: they carry no run or step identity, so a delayed older commit
/// cannot safely settle a newer stream.
#derive(Eq)
priv struct RunState {
  // Provisional response and reasoning share one native stream reducer.
  // Durable commits never clear a potentially newer, run-scoped stream.
  live : @engine_session.Stream
  // The retry the engine is waiting out, from `stream_retry` until the
  // replacement attempt produces a delta or the step moves on. Shown in place
  // of the step heartbeat so a backoff does not read as a hang.
  retrying : RetryNotice?
  // Highest durable event already known when this run opened. Only reasoning
  // committed after this frontier can visually de-duplicate this run's sealed
  // preview; identical text from an earlier turn is unrelated.
  reasoning_frontier : Int32
  // Sub-runs this turn has in flight, in the order they started. Live-only:
  // nothing persists a sub-run's progress, so a reload mid-turn shows the
  // tool call pending with no lane under it.
  subruns : Array[@subrun.Lane]
  usage_tokens : Int32
}

///|
/// The state a turn starts from. A conversation with no run open holds one
/// too: every field means "nothing observed".
fn RunState::empty() -> RunState {
  {
    live: @engine_session.Stream::empty(),
    retrying: None,
    reasoning_frontier: 0,
    subruns: [],
    usage_tokens: 0,
  }
}

///|
fn RunState::for_run(reasoning_frontier : Int32) -> RunState {
  { ..RunState::empty(), reasoning_frontier, }
}

///|
/// One conversation's full client-side state. Each conversation maps to a
/// durable engine session and, while running, to its own `--serve` engine
/// process in the host — several conversations can run turns concurrently,
/// so everything a run touches lives here rather than on the model.
#derive(Eq)
priv struct Conversation {
  // The device channel this conversation lives on. Its transcript, runs,
  // and every op it issues belong to that channel; two devices may hold
  // the same session id without aliasing.
  device : @interop.ChannelId
  // Durable engine session backing this conversation; consecutive runs share
  // it so the agent keeps context between prompts.
  session_id : String
  schedule_check : ScheduleCheck
  // Live records accept engine mutations. An archived record is a read-only
  // snapshot source until an unarchive notification moves it back to live.
  record : ConversationRecord
  // The host store and the conversation's durable location travel together.
  // The registry separately determines whether the checkout is available.
  checkout : HostCheckout
  // The composer's launch mode for a conversation that has not begun: run
  // the first prompt in a fresh host-named worktree instead of the
  // workspace root. Consumed by the create-then-start chain, which binds
  // `checkout` to `Worktree` and clears this.
  worktree : @composer.WorktreeChoice
  // The model this conversation's next turn runs with, chosen on the
  // composer's chip. Per conversation, not per app: a long refactor can sit
  // on the high tier while a quick question beside it stays cheap. Born from
  // the model its session recorded (`model.json`, via the sidebar listing),
  // else the page's `default_model` — or, for a conversation the page first
  // meets through a live run, from that run's tier. Nothing but the chip changes it
  // afterwards: a start is always older than the composer, so echoing one
  // back would undo a choice the user has already made for the next turn.
  engine_model : @deepseek.Model
  // The reasoning this conversation runs on. `None` follows the page's
  // preference for the model's family (`Model::reasoning_for`): a new chat,
  // or a stored session that recorded no model. It is pinned when the
  // conversation is opened from its session's record, when its first turn
  // is submitted, and when the chip picks one for a started conversation —
  // a later pick in some new chat must not change this one.
  reasoning : @protocol.Thinking?
  // Model-native OpenAI OAuth reasoning effort pinned to this conversation once
  // chosen or submitted. `None` follows the page preference or model default.
  reasoning_effort : String?
  // Complete base prompt captured for this draft; stored chats keep their prompt.
  // None while a new draft awaits its host's first settings snapshot.
  system_prompt : String?
  // Root-authored prompt snapshot for submission and delivery recovery. The
  // live textarea value is component-local and is copied here atomically only
  // when the user submits; a rejection may write recovered text back here.
  task : String
  // Root-authored mention snapshot paired with `task`. Editor comments and
  // recovery can add chips here; ordinary local chip edits stay in the
  // component until submission.
  mentions : Array[Mention]
  images : Array[@composer.Image]
  // Unsent non-literal PDF edits accumulated in the preview panel for
  // Typst-backed PDFs, prepended invisibly to the next submitted prompt.
  pdf_manual_edits : Array[@mention_context.PdfManualEdit]
  // Whether the component-local composer currently holds unsent writing.
  // Only empty/non-empty transitions update this flag; the text itself stays
  // outside the root Model. It lets each workspace retain its single unsent
  // draft across navigation without putting every keystroke through root update.
  composer_draft_present : Bool
  // Where this conversation's run stands; see `RunPhase`. Replaces the old
  // `running`/`active_run_id`/`status` trio, whose redundant encodings could
  // drift apart (running with no id was "starting" only by convention).
  run : RunPhase
  // The most recent run id this conversation has owned, kept after the run
  // finishes. Compaction is requested while the engine is idle, so its
  // engine events arrive stamped with this id once the run phase is already
  // back to `NoRun`; routing them needs the retained id.
  last_run_id : String?
  // Last Host `run_id` whose completion already bumped `excerpt_revision`,
  // keeping `CancelNotOpen`, `RunsSettled`, and late `Finished` idempotent.
  excerpt_bumped_run : String?
  // Workflows this conversation's snippets announced, one row per subagent.
  // Live-only, like the lanes: the run's journal and the children's own
  // transcripts in the store are the record, and a reload rebuilds nothing
  // here until the next bracket or entry arrives.
  workflows : Array[@workflow.Run]
  // A run finished while this conversation was off screen and the user has
  // not looked since: the sidebar's running pulse settles into a solid dot
  // (accent for success, warn otherwise) until the conversation is opened.
  unseen_finish : Bool
  // When this page saw the current run begin, for the composer row's elapsed
  // span. `None` whenever that moment is not this page's to know — a run
  // adopted from a reconnect started before we were watching, and guessing
  // from the moment we noticed would report a wrong, always-too-short age.
  run_started_ms : Double?
  // The git branch checked out in the workspace, reported by the host's
  // `workspace_branch` op — display only (composer chip). `None` until a probe
  // answers (or when it fails); `Some("")` when the workspace is not a
  // repository. Either way the chip hides. Refreshed when a run starts, a
  // stored session opens, and a run finishes.
  branch : String?
  // How much uncommitted work sits on that branch, answered by the same probe
  // and shown beside it. `None` whenever `branch` is.
  diffstat : DiffStat?
  // Which base the probe that produced that diffstat was told to measure from,
  // echoed back by the reply. Compared against the base a pull request later
  // reports, it is how a diffstat measured from the host's guess — or from a
  // base the pull request has since been retargeted away from — is noticed and
  // measured again. Not `DiffStat::base`: that is the ref the host resolved the
  // hint to, so comparing the two would never agree and would probe forever.
  diffstat_hint : String?
  // The newest branch probe. Replies carry it, so one that is still counting
  // untracked files cannot land on top of a later probe's answer — a run's
  // start and its finish each issue one, and so does opening the popover.
  branch_generation : Int32
  // What GitHub says about that branch; see `PullRequestProbe`. `None` until
  // the first lookup is issued.
  pull_request : PullRequestProbe?
  // The newest pull-request lookup, counted the same way and for the same
  // reason. It sits out here rather than in the probe because clearing the
  // probe must not rewind it — see `Conversation::forget_pull_request`.
  pull_request_generation : Int32
  // Everything belonging to the turn in flight; see `RunState`.
  turn : RunState
  // Follow-ups submitted into an open run and not yet acknowledged. Queue
  // additions leave when the Desktop host accepts the in-memory mutation;
  // steers leave on their exact id-bearing receipt, or with the run they
  // belong to. Canonical User text never claims ownership, so identical
  // steers from multiple clients cannot collide.
  pending_steers : Array[PendingSteer]
  // Prompts waiting in the Desktop engine process to become later turns.
  // They are transient controller state and never part of the transcript.
  queued_inputs : Array[QueuedInput]
  // The queued prompt currently loaded into the main composer for editing.
  queue_edit : QueueEdit?
  // The permission question this conversation's engine is blocked on, if any.
  //
  // A field rather than a queue because the engine can only be blocked on one
  // at a time: the tool that asks is not `concurrent_safe`, so no second tool
  // is running beside it to ask a second question. If that ever changes, this
  // becomes a queue and the composer has to decide what showing two at once
  // means.
  pending_approval : PendingApproval?
  // The one prompt in flight: submitted, no answer yet. There is at most one
  // — Send is refused while a run is open — so this is a field, not a queue.
  //
  // It exists for a single outcome: a definite refusal, which returns the
  // draft to the composer with its mention chips intact. Every other ending
  // just clears it. It deliberately outlives `run: Starting(..)`, because a
  // competing run replaces that phase and the refusal that competition causes
  // arrives after it.
  pending_prompt : PendingPrompt?
  // User prompts submitted or applied on this client that still await their
  // tagged durable `User` commit. Includes the turn's initial prompt, a
  // promoted queued follow-up, and any mid-run steers applied before the
  // follower delivers their commit.
  prompt_previews : Array[PendingPrompt]
  // Tagged `User` submission IDs already reflected in `messages`, preventing a
  // `SteerApplied` or `Started` event that arrives after its durable commit
  // from re-inserting a duplicate provisional bubble.
  seen_user_submissions : Array[String]
  // A large semantic-search selection is being materialized for a submitted
  // prompt. This is separate from `mentions`: the user may change the visible
  // search selection while the Host prepares the captured snapshot, but that
  // edit must never cancel or alter the prompt already in flight.
  pending_semantic_submission : PendingSemanticSubmission?
  // The durable transcript: what `session.load` snapshots and `session.event`
  // commits said, nothing else (`prompt_previews` holds provisional user rows
  // until their tagged commits land). Every failure the record will never carry
  // is reported to the user directly instead, so no client-local failure row has
  // to be placed in a chronology it does not belong to. Copy-on-write.
  messages : Array[@transcript.TranscriptItem]
  // The highest durable sequence `messages` reflects: commits at or below it
  // are already applied, `watermark + 1` applies next, and anything later is
  // a gap — this client missed a broadcast — answered by a reload.
  watermark : Int32
  prediction : @wire.PredictionRecord?
  // Where the durable transcript stands relative to the store; see
  // `TranscriptSync`.
  sync : TranscriptSync
  // Shared command interaction state; durable commits confirm Local goals.
  controls : @engine_session.State
  // `!` commands submitted from this conversation's composer that are still
  // running in a terminal tab, oldest first. A command leaves the list when
  // its tab reports; its output is then sent as a message.
  shell_commands : Array[ShellCommand]
}

///|
/// One `!` command in flight. `id` names its terminal tab, so the tab's
/// report retires exactly this command even when the same text runs twice.
using @composer {type ShellCommand}

///|
/// One follow-up submitted into an open run. A queued follow-up waits for its
/// host reply; a steer waits for its id-bearing receipt. The globally unique
/// `submission_id` is the only ownership proof. The original draft shape is
/// retained so a definitive refusal can restore it to the composer without
/// exposing the serialized mention envelope.
#derive(Eq)
priv struct PendingSteer {
  submission_id : String
  // The run this steer was sent into. A receipt names it too, which is what
  // stops a late echo from settling an entry belonging to a newer run.
  run_id : String?
  content : String
  draft : String
  mentions : Array[Mention]
  images : Array[@composer.Image]
  // The action this particular submission took. The setting may change while
  // it is in flight, so presentation cannot be derived from the current
  // global default.
  behavior : FollowupBehavior
}

///|
/// One prompt waiting in the Desktop engine's in-memory follow-up queue.
#derive(Eq)
priv struct QueuedInput {
  images : Array[@composer.Image]
  id : String
  content : String
}

///|
/// A permission question the engine announced and is blocked on. `detail` is
/// the permission, `body` the program it would be spent on. Write requests
/// decode their content string from the argument object; source is shown verbatim.
///
/// `run_id` is the run this question belongs to. It rides the answer so a
/// decision the user takes a while over cannot settle a question in a later
/// run that happens to reuse the id sequence.
#derive(Eq)
priv struct PendingApproval {
  /// The id the decision carries back. Reused verbatim across a replay: a
  /// rejoining page answers the same question, not a new one.
  id : String
  run_id : String?
  tool_name : String
  detail : String
  /// What would actually run, verbatim. The card shows it: `detail` names the
  /// permission, and a permission with its subject off screen is not something
  /// anyone can decide on.
  body : String?
  // Set once the answer has been handed to the host, so a second click cannot
  // send a second decision for the same question. The card stays on screen
  // until the engine's `approval_resolved` retires it, because until then the
  // answer has not demonstrably arrived.
  answered : Bool
}

///|
/// The prompt half of the same idea, minus the queue: see
/// `Conversation::pending_prompt`.
#derive(Eq)
priv struct PendingPrompt {
  submission_id : String
  draft : String
  mentions : Array[Mention]
  images : Array[@composer.Image]
  pdf_manual_edits : Array[@mention_context.PdfManualEdit]
}

///|
fn PendingPrompt::composer_draft(self : PendingPrompt) -> @composer.Draft {
  { task: self.draft, mentions: self.mentions, images: self.images, }
}

///|
fn Conversation::with_provisional_prompt(
  self : Conversation,
  prompt : PendingPrompt,
) -> Conversation {
  if self.seen_user_submissions.contains(prompt.submission_id) ||
    self.prompt_previews.any(existing => {
      existing.submission_id == prompt.submission_id
    }) {
    self
  } else {
    { ..self, prompt_previews: [..self.prompt_previews, prompt], }
  }
}

///|
fn Conversation::without_provisional_prompt(
  self : Conversation,
  submission_id : String,
) -> Conversation {
  if !self.prompt_previews.any(existing => {
      existing.submission_id == submission_id
    }) {
    self
  } else {
    {
      ..self,
      prompt_previews: self.prompt_previews.filter(existing => {
        existing.submission_id != submission_id
      }),
    }
  }
}

///|
fn Conversation::record_user_submission(
  self : Conversation,
  item : @protocol.SessionItem,
) -> Conversation {
  match item {
    @protocol.User({ submission_id: Some(id), .. }) => {
      let next = self.without_provisional_prompt(id)
      if next.seen_user_submissions.contains(id) {
        next
      } else {
        { ..next, seen_user_submissions: [..next.seen_user_submissions, id], }
      }
    }
    _ => self
  }
}

///|
/// The draft and action captured when a large semantic selection was
/// submitted, waiting for its immutable file. The live composer keeps
/// tracking the Search explorer meanwhile, so the completion callback sends
/// this snapshot and leaves whatever the user selected since as the next
/// draft. Replies carry only the submission id and result; a retry gets a
/// new id even for the same selection.
#derive(Eq)
priv struct PendingSemanticSubmission {
  submission_id : String
  reference : @mention_context.SemanticSearchReference
  task : String
  mentions : Array[Mention]
  followup : @composer.FollowupChoice?
}

///|
/// Whether the conversation's durable transcript is up to date with the
/// store, a generation-tagged re-read is in flight, or a bounded retry round
/// has stopped. Commits stay buffered across every failure. A later commit,
/// reconnect, or explicit open starts a fresh generation from `ReloadFailed`.
#derive(Eq)
priv enum TranscriptSync {
  Synced
  Reloading(
    generation~ : Int32,
    attempt~ : Int32,
    buffered~ : Array[BufferedCommit],
    // A durable boundary arrived after this request started. Keep the read
    // single-flight, then run one more generation so an older in-flight
    // snapshot cannot become the final view of that boundary.
    reload_after_current~ : Bool,
  )
  ReloadFailed(generation~ : Int32, buffered~ : Array[BufferedCommit])
}

///|
#derive(Eq)
priv struct BufferedCommit {
  sequence : Int32
  ts : Double?
  item : @protocol.SessionItem
}

///|
/// The work surface remains mounted beneath management dialogs.
#derive(Eq)
priv enum Screen {
  Chat
}

///|
type SettingsSection = @settings_tabs.Section

///|
/// One accepted mention, shown as a chip above the composer and folded into
/// the outgoing prompt's `<user_mentions>` envelope on send. `ref` is the
/// envelope form itself (`$` skill, `#` symbol, or an editor comment) — the
/// single source for the chip's glyph/label/jump target (`mention_chip`) and
/// for dedup. `range` keeps the full resolved range the envelope's
/// `file:line` cannot carry, so a draft chip's jump still selects the exact
/// span (`None` for a skill or an unplaced symbol).
type Mention = @composer.Mention

///|
/// Whether the host bridge is up — three states the old `bridge_ready` bool
/// plus "why not" string encoded with an empty-string sentinel: still
/// probing for the injected bridge, connected, or given up with a reason.
#derive(Eq)
priv enum BridgeState {
  Connecting
  Connected
  BridgeLost(String)
  // A browser reached a host built for another `HostProtocolRevision`. Its
  // socket stays closed until the user refreshes devices or reloads the page.
  HostIncompatible
}

///|
/// The latest identity-bearing storage fact this connection observed for one
/// conversation. Deletion is distinct from both lists: encoding all three
/// states prevents a stale unversioned reply from resurrecting a deleted row.
/// A later Started carrying the exact durable store is the creation fact that
/// can supersede deletion without waiting for a reconnect.
#derive(Eq)
priv enum ArchiveDisposition {
  ArchiveLive
  ArchiveStored
  ArchiveDeleted
}

///|
/// One durable archive identity. Session ids may repeat across project
/// stores, so archive actions, notifications, and tombstones always retain
/// the host-listed workspace beside the id.
#derive(Eq)
priv struct ArchiveRecordKey {
  session : String
  workspace : @common.Uri
}

///|
fn ArchiveRecordKey::matches(
  self : ArchiveRecordKey,
  item : @transcript.SessionListItem,
) -> Bool {
  item.id == self.session && item.workspace == self.workspace
}

///|
/// Bind a host protocol workspace path to the channel that produced it. A
/// blank or malformed path invalidates the notification: every durable
/// record belongs to a workspace store, so a key without one names nothing.
fn ArchiveRecordKey::from_protocol(
  channel : @interop.ChannelId,
  session : String,
  workspace : String,
) -> ArchiveRecordKey? {
  guard @resource.of_path(channel, workspace) is Some(resource) else {
    return None
  }
  Some({ session, workspace: resource, })
}

///|
/// Encode the selected store for a request only when its resource belongs to
/// the channel that produced it.
fn ArchiveRecordKey::workspace_payload(
  self : ArchiveRecordKey,
  channel : @interop.ChannelId,
) -> String? {
  if @resource.belongs_to(self.workspace, channel) {
    Some(self.workspace.path)
  } else {
    None
  }
}

///|
/// Whole-list replies do not carry a revision and can predate a notification,
/// so they are reconciled through this override until the next connection
/// boundary starts a fresh authoritative list round.
#derive(Eq)
priv struct ArchiveOverride {
  key : ArchiveRecordKey
  disposition : ArchiveDisposition
}

///|

///|
#derive(Eq)
priv struct ApprovalMirror {
  generation : Int32
  approvals : Array[RecoveredApproval]
}

///|
/// One registered project workspace on a connected device channel, combining
/// its absolute URI with its host-mirrored worktree rows and desktop settings.
/// Detaching a project drops its `Workspace` entry along with both mirrors.
#derive(Eq)
priv struct Workspace {
  uri : @common.Uri
  // This workspace's worktree registry rows, refreshed with the project list
  // and replaced wholesale by `worktree.changed`. `None` until the first
  // authoritative list or broadcast arrives on this connection.
  worktrees : WorkspaceWorktrees?
  // This workspace's desktop-owned settings mirror
  // (`<workspace>/.openseek/settings.json`), fetched with the project list and
  // replaced wholesale by `workspace.settings_changed`. `None` until loaded,
  // which reads as the safe Local default.
  settings : WorkspaceSettings?
}

///|
fn Workspace::Workspace(
  uri : @common.Uri,
  worktrees? : WorkspaceWorktrees,
  settings? : WorkspaceSettings,
) -> Workspace {
  { uri, worktrees, settings, }
}

///|
/// Everything that exists once per connected device channel. The app holds
/// one entry per channel in `Model::devices` — exactly one today (the page's
/// own host); the multi-device console renders one sidebar group per entry.
#derive(Eq)
priv struct DeviceState {
  questions : @user_questions.Model
  approval_snapshot : ApprovalMirror?
  // The channel this state mirrors.
  channel : @interop.ChannelId
  // Whether the relay's latest roster reported this device as online.
  // Desktop's Local host is always online; SSH hosts track their bridge state.
  // An active relay device keeps its runtime state and reconnect loop even if
  // this advisory flag drops to false.
  online : Bool
  // Whether the channel's host bridge is up; see `BridgeState`.
  bridge : BridgeState
  // Page-unique identity of this remote device connection lifecycle. A
  // removed device may later return with the same relay id; delayed socket
  // callbacks and reconnect timers carry the old value and are ignored.
  // The desktop's non-WebSocket Local channel always uses 0.
  websocket_epoch : Int32
  // Advances when reconnect backoff expires. The terminal component observes
  // this transport input and opens exactly one socket for each attempt.
  reconnect_attempt : Int32
  // Consecutive WebSocket losses since the last successful connection.
  // Drives the reconnect backoff and the BridgeLost threshold; always 0 for
  // the proton channel, whose bridge never reconnects.
  reconnect_failures : Int32
  // A reconnect attempt was deferred because the browser document was hidden.
  // Cleared and retried immediately when the document returns to the foreground.
  reconnect_paused : Bool
  // Incremented at every BridgeReady. Session-list replies carry the value
  // captured when their request was issued, so a reply from a dead connection
  // cannot overwrite the lists rebuilt after reconnect.
  connection_generation : Int32
  // Page-lifetime request tokens for the independently fetched sidebar
  // collections. Connection generation rejects dead sockets; these reject an
  // older reply from the same connection after a newer request was issued.
  sessions_request_generation : Int32
  archived_request_generation : Int32
  projects_request_generation : Int32
  worktrees_request_generation : Int32
  workspace_settings_request_generation : Int32
  // Durable sessions known to the engine's store, newest first, refreshed
  // when the workspace catalog is adopted and when a run reaches the store. A
  // new conversation appears here once its first turn has been persisted.
  sessions : Array[@transcript.SessionListItem]
  // Conversations the host has archived (durable record moved into the
  // store's `archived` twin); the sidebar tucks their rows under a collapsed
  // "Archived" group with an unarchive control. Reported by the host in the
  // same entry shape as the live list.
  archived : Array[@transcript.SessionListItem]
  // Per-session archive facts newer than an unversioned whole-list reply.
  // Cleared only at BridgeReady, before the new connection rebuilds its
  // workspace and session catalogs.
  archive_overrides : Array[ArchiveOverride]
  // Per-session attached PR URLs synced via `session.artifacts_changed` or
  // overview mutations newer than the last `session.list` reply. Cleared on
  // BridgeReady before the fresh session list arrives.
  session_pull_requests : Map[String, Array[String]]
  // Registered project workspaces in host registration order, each owning its
  // worktree registry and settings mirrors. The sidebar shows one section per
  // entry.
  workspaces : Array[Workspace]
  project_catalog : Result[Unit, String]?
  // A live run named a store before workspace.list could identify it.
  retry_runs_after_catalog : Bool
  // Latest registry broadcast while the host's store metadata is in flight.
  projects_before_list : (Array[@common.Uri], Result[@common.Uri, String]?)?
  chat_root : Result[@common.Uri, String]?
  // Host-issued session store identifier. It is never a registered project or a file root.
  conversation_workspace : @common.Uri?
  directory_generation : Int32
  conversation_directory : (String, ConversationDirectory)?
  // This host's engine endpoint settings (`settings.get`/`settings.set`,
  // kept fresh by `settings.changed`), mirrored per device so one host's
  // replies and broadcasts can only ever land on its own entry.
  host_settings : HostSettingsMirror
  // This host's ChatGPT Plus/Pro OAuth sign-in state and live model catalog.
  openai_oauth : OpenAIOAuthState
  openai_oauth_generation : Int32
  // Last selected destination for New, either a project or the independent
  // store. None means this host has no selection yet.
  active_store : @common.Uri?
}

///|
/// One device known to this page: desktop's Local host, a configured SSH host,
/// or a computer listed by the relay's `/v2/devices` roster. An offline relay
/// device that has never connected on this page carries `state: None` (no
/// WebSocket subscription, no conversations); once activated, `state` holds
/// its live `DeviceState` until the device leaves the account or is removed.
#derive(Eq)
priv struct Device {
  channel : @interop.ChannelId
  name : String
  hostname : String?
  state : DeviceState?
}

///|
fn Device::id(self : Device) -> String {
  self.channel.device_id()
}

///|
fn Device::is_online(self : Device) -> Bool {
  self.state.map_or(false, dev => dev.online)
}

///|
fn Device::bridge(self : Device) -> BridgeState? {
  self.state.map(dev => dev.bridge)
}

///|
fn Device::active(
  state : DeviceState,
  name? : String,
  hostname? : String,
) -> Device {
  let name = name.unwrap_or_else(() => {
    match state.channel {
      Local => "MoonBit 365"
      Remote(id) => id
    }
  })
  { channel: state.channel, name, hostname, state: Some(state), }
}

///|
fn Device::to_meta(self : Device) -> DeviceMeta {
  {
    id: self.id(),
    name: self.name,
    hostname: self.hostname,
    online: self.is_online(),
  }
}

///|
fn empty_device_state(
  channel : @interop.ChannelId,
  online~ : Bool = true,
) -> DeviceState {
  {
    channel,
    online,
    bridge: Connecting,
    websocket_epoch: 0,
    reconnect_attempt: 0,
    reconnect_failures: 0,
    reconnect_paused: false,
    connection_generation: 0,
    approval_snapshot: None,
    questions: @user_questions.Model(),
    sessions_request_generation: 0,
    archived_request_generation: 0,
    projects_request_generation: 0,
    worktrees_request_generation: 0,
    workspace_settings_request_generation: 0,
    sessions: [],
    archived: [],
    archive_overrides: [],
    session_pull_requests: {},
    workspaces: [],
    project_catalog: None,
    retry_runs_after_catalog: false,
    projects_before_list: None,
    chat_root: None,
    conversation_workspace: None,
    directory_generation: 0,
    conversation_directory: None,
    host_settings: HostSettingsMirror::loading(),
    openai_oauth: OpenAIOAuthState::empty(),
    openai_oauth_generation: 0,
    active_store: None,
  }
}

///|
/// The owner key plus the archive-fact cursor at which its component entry
/// was created. A reused session id can therefore name a new entry without
/// intercepting commands that were already queued by the archived entry.
type ComposerActionIdentity = @composer.Identity

///|
/// The one custom select menu currently open in the desktop. Explicit
/// variants keep mutually exclusive menus deterministic across composer and
/// session tray views.
#derive(Eq)
priv enum SelectMenu {
  OpenSeekModelMenu
  OpenSeekReasoningMenu
  OpenSeekApprovalMenu
  TrayEnvironmentMenu(ssh_open~ : Bool, hover_seq~ : Int32)
  TrayProjectMenu(
    query~ : String,
    github_open~ : Bool,
    owner_open~ : Bool,
    hover_seq~ : Int32,
  )
  TrayBranchMenu
}

///|
fn SelectMenu::same_menu(self : SelectMenu, other : SelectMenu) -> Bool {
  match (self, other) {
    (TrayEnvironmentMenu(..), TrayEnvironmentMenu(..)) => true
    (TrayProjectMenu(..), TrayProjectMenu(..)) => true
    _ => self == other
  }
}

///|
/// Lifecycle of the bring-your-own-key setup modal:
/// - `Armed`: eligible to open when a settled host snapshot lacks a usable endpoint.
/// - `Open`: modal is visible over the page.
/// - `Dismissed`: the user answered "Not now" for this session; stays quiet
///   across reconnects and focus switches until a usable endpoint re-arms it
///   or the user explicitly opens setup.
#derive(Eq)
priv enum ApiSetupState {
  Armed
  Open
  // Waiting for Done's final API-key save to succeed before closing.
  Closing
  Dismissed
}

///|
fn ApiSetupState::is_open(self : ApiSetupState) -> Bool {
  self is (Open | Closing)
}

///|
fn ApiSetupState::close(self : ApiSetupState) -> ApiSetupState {
  match self {
    Open | Closing => Armed
    Armed | Dismissed => self
  }
}

///|
/// Wide-column visibility and narrow-drawer visibility are stored separately so
/// drawer interactions never disturb the desktop sidebar preference and viewport
/// flips across `NarrowBreakpoint` need no save/restore snapshot.
#derive(Eq)
priv struct SidebarState {
  desktop_open : Bool
  drawer_open : Bool
  pending_reveal : @conversation.Id?
}

///|
/// The exact OpenSeek row the user selected. This is application navigation
/// state, independent of the Sidebar's rendering identity.
#derive(Eq)
priv struct ConversationSelection {
  channel : @interop.ChannelId
  session : String
  workspace : @common.Uri
  record : ConversationRecord
}

///|
fn ConversationSelection::matches_id(
  self : ConversationSelection,
  id : @conversation.Id,
) -> Bool {
  let record_matches = match (self.record, id.source()) {
    (LiveRecord, @conversation.OpenSeekLive)
    | (ArchivedRecord, @conversation.OpenSeekArchived) => true
    _ => false
  }
  record_matches &&
  self.channel.uri_authority() == id.channel() &&
  self.session == id.conversation() &&
  id.root() is Some(root_path) &&
  root_path == self.workspace.path
}

///|
fn ConversationSelection::matches_record(
  self : ConversationSelection,
  channel : @interop.ChannelId,
  session : String,
  workspace : @common.Uri,
  record : ConversationRecord,
) -> Bool {
  self.channel == channel &&
  self.session == session &&
  self.workspace == workspace &&
  self.record == record
}

///|
/// A blocking first-load failure belongs to the row the user selected, not
/// to the last conversation whose transcript happened to load successfully.
#derive(Eq)
priv struct ConversationLoadFailure {
  target : ConversationSelection
  message : String
}

///|
#derive(Eq)
priv enum ChatSelection {
  HostSelection(ConversationSelection)
  CloudSelection(account~ : String, session~ : String)
  CloudDraftSelection(account~ : String, id~ : String)
}

///|
#derive(Eq)
priv enum WorkSidebarLayout {
  BrowseByProject
  RecentConversations
}

///|
fn WorkSidebarLayout::parse(value : String) -> WorkSidebarLayout? {
  match value {
    "projects" => Some(BrowseByProject)
    "recent" => Some(RecentConversations)
    _ => None
  }
}

///|
fn WorkSidebarLayout::wire(self : WorkSidebarLayout) -> String {
  match self {
    BrowseByProject => "projects"
    RecentConversations => "recent"
  }
}

///|
#derive(Eq)
priv struct DisplayPreferences {
  theme : Theme
  language : @i18n.Preference
  app_font_size : AppFontSize?
  minimal_transcript : Bool
  notification_corner : NotificationCorner
  tree_layout : @fileeditor.TreeLayout
  work_sidebar_layout : WorkSidebarLayout
}

///|
/// Controlled open request for the self-contained Quick Open component.
/// Captures the owning conversation and Cloud credential scope at open time so
/// root reconciliation can retire the modal immediately on session switches
/// without reading editor-tab projections or internal search state.
#derive(Eq)
priv struct QuickOpenSession {
  owner : @interop.ConversationIdentity
  cloud_access : @cloud_client.Access?
  request : @quick_open.OpenRequest
}

///|
#derive(Eq)
priv struct Model {
  pending_previews : Map[
    @interop.ConversationIdentity,
    Array[@protocol.PreviewOpenRequest],
  ]
  cloud : @cloud.State
  chat_navigation_generation : Int32
  ssh_ui : SshUi
  // All devices known to this page in stable order: the desktop window's Local
  // host and configured SSH hosts, or a browser console's account devices
  // (empty until the roster loads via `apply_roster`). Offline relay devices
  // that have never connected carry `state: None`.
  devices : Array[Device]
  // Last WebSocket lifecycle identity issued by this page. It deliberately
  // survives sign-out, so re-adding the same relay device cannot collide with
  // a reconnect timer queued by its retired connection.
  websocket_epoch : Int32
  // The device channel selected by in-app navigation — this is not DOM or
  // window focus. Settings, the composer, and the active conversation
  // all target it. The desktop window is born with `Local`; a browser console
  // stays on an inert `Local` default until the roster verifies and connects
  // the device required by its `?device=` query.
  focused : @interop.ChannelId
  // The focused host's committed prompt default and its unsaved editor buffer.
  default_prompt : @prompt.Model
  // The tier a new conversation is born with: whatever was last picked in
  // the composer, persisted page-locally. The model a turn actually runs
  // with is the conversation's own `engine_model`, never this.
  default_model : @deepseek.Model
  // The agent a new conversation is born with: whichever provider group the
  // unified model chip was last picked from, persisted page-locally. An
  // existing conversation never reads this — its agent is fixed at creation.
  default_agent : AgentChoice
  // Absent conversations use auto-review.
  conversation_approval_modes : Array[(String, @protocol.OpenSeekApproval)]
  // `@conversation.Id::key()` strings pinned to the top of their sidebar list.
  pinned_conversations : Array[String]
  // The DeepSeek (and non-GLM custom-model) reasoning choice new chats start
  // from, and the fallback for a stored session that recorded none. GLM
  // keeps a separate preference below because its forced-thinking low mode
  // is the useful default for ordinary tasks. A started conversation runs on
  // its own `Conversation::reasoning` once it has one.
  openseek_reasoning : @protocol.Thinking
  glm_reasoning : @protocol.Thinking
  openai_oauth_reasoning : String?
  max_steps : String
  // Device-less Cloud's follow-up behavior, kept in the browser (see
  // `CloudFollowupBehaviorStorageKey`); a page with a host uses its settings.
  cloud_followup_behavior : FollowupBehavior
  // A new API key typed into the focused host's form, staged here until
  // saved through `settings.set`. The host settings themselves live on each
  // `DeviceState`.
  setup_api_key : String
  // Monotonic counter incremented on every edit/clear of `setup_api_key` so a
  // failed older write never overwrites a newer staged or submitted key.
  setup_api_key_generation : Int32
  // Manual redirect URL or authorization code input while signing in via OpenAI OAuth.
  openai_oauth_callback_input : String
  api_connection_probe : ApiConnectionProbe?
  // What the focused host's provider says the configured credential or
  // MoonBit 365 account can still spend, read through `settings.balance`.
  api_balance : ApiBalanceState
  // The custom-model editor, open while `Some`. Its draft lives here rather
  // than in the settings page so navigating cannot lose typed fields.
  custom_model : CustomModelDraft?
  // Lifecycle of the API-setup modal (`Armed`, `Open`, or `Dismissed`). Every
  // settled settings snapshot decides it through `settle_api_setup`, and
  // `sync_native_dialogs` keeps the `<dialog>` element synchronized with it.
  api_setup : ApiSetupState
  session_search : @session_search.Model
  session_search_hosts : HostSessionSearchState
  github_import : GithubPicker?
  cloud_project_editor : CloudProjectEditor?
  cloud_new_session_pending : Bool
  session_import_dialog : @session_import.Model
  cloud_subagents : CloudSubagents?
  cloud_subagents_generation : Int32
  export_dialog : @export_dialog.Model
  file_share_dialog : @export_dialog.Model
  downloads : @downloads.Model
  workspace_settings_dialog : WorkspaceSettingsDialog?
  // Whether this page runs on an Apple platform (macOS/iOS) so keyboard
  // shortcut labels match the global shortcut listener's Cmd vs Ctrl mapping.
  is_apple : Bool
  // Whether this page is the desktop window (the proton webview) rather than
  // a browser reached through a relay. Probed once at startup. Gates the
  // self-update flow: applying an update swaps the
  // bundle under the desktop process and relaunches through the window's
  // close path — from a browser tab, `window.close()` exits nothing, and the
  // update would yank the app out from under whoever is at the machine.
  is_desktop : Bool
  // Whether this page was loaded from the domestic web origin (`moonbit365.cn`).
  // Probed once at startup so rendering and updates remain pure.
  domestic_site : Bool
  // The APK still uses the relay console, but already has the app installed.
  // Read from the shell's User-Agent token once at startup.
  is_android_app : Bool
  // Device capabilities do not change when rotation crosses NarrowBreakpoint.
  mobile : Bool
  // Mobile shells with native navigation (iOS and Android) build Workspaces
  // from the mounted project tree.
  native_sidebar : Bool
  // Whether the native window is currently focused. Conversation navigation
  // has its own `focused` channel; both facts, together with `screen`, decide
  // whether a completed turn was actually visible to the reader.
  window_focused : Bool
  // Whether the browser document is currently hidden (background tab, locked
  // screen, or backgrounded mobile WebView). Gates background reconnect probes
  // for offline remote devices until the page returns to the foreground.
  page_hidden : Bool
  // Installed package version supplied by the native host's `app.info` op.
  app_version : String
  // Stable per-page identifier tying `/mcp` sockets to originating Cloud prompts.
  cloud_client_id : String
  // From the same op: a development build's console entry URL, the loopback
  // origin the host serves this frontend on for the system browser. None in
  // a release build and in a browser page.
  console_url : String?
  // The page's account layer: the relay session and the device roster (see
  // `ConsoleState`). The desktop window carries it too, settled from the
  // start on its own host as the one device `local`, so both pages boot and
  // gate alike.
  console : ConsoleState
  // The latest host preference is retained even while a fixed theme is
  // selected, so switching Settings back to System applies the current value.
  system_dark : Bool
  display : DisplayPreferences
  locale : @i18n.Locale
  fps_overlay_enabled : Bool
  // Whether the viewport is phone-narrow (at most `NarrowBreakpoint` wide).
  // Seeded from the window at startup and kept fresh by the resize
  // subscription; the value must agree with index.html's one mobile media
  // query, so layout-dependent behavior (the sidebar drawer, the file
  // panel's drill-down) flips exactly where the CSS does.
  narrow : Bool
  // Wide-column and narrow-drawer visibility for the left sidebar.
  sidebar : SidebarState
  // Right-panel visibility is shared by the shell grid, file-editor lifecycle,
  // and native Browser geometry, so the application root is its single owner.
  // The right-panel component receives these values as read-only input.
  right_panel_open : Bool
  right_panel_menu_open : Bool
  // Reported by the tab-menu component so native views yield to its surface.
  dock_tab_menu_open : Bool
  right_panel_expanded : Bool
  // Terminal tabs and their connection snapshots affect both the component
  // view and root layout. The root owns the opaque state once so neither side
  // reports a second visibility copy back to the other.
  jobs : @jobs.State
  // The overview's changes card data: the pull requests and branches the
  // agent attached to a conversation.
  changes : @session_changes.State
  // Monotonic per-conversation invalidation counter for inline file excerpts
  // (`openseek-file view`), bumped on turn settlement and artifact changes.
  excerpt_revisions : Map[@interop.ConversationIdentity, Int32]
  cloud_excerpt_sync : Map[@interop.ConversationIdentity, CloudExcerptWatermark]
  // Whether the conversation overview is on screen. A window preference, like
  // the detailed transcript: it stays across conversation switches and
  // launches. The stylesheet decides whether it is a rail or a panel.
  overview_open : Bool
  // Sidebar project keys explicitly folded by the user (`@project.Id::key()`),
  // persisted in localStorage so project disclosure survives reloads.
  folded_projects : Array[String]
  // Whether the one-time MoonBit 365 provider privacy notice above the Work
  // composer is pending load, visible, or acknowledged.
  moonbit365_privacy_notice : MoonBit365PrivacyNoticeState
  // Whether the browser page is hosted on moonbit365.cn and must display the
  // Mainland China MIIT ICP filing link on Cloud views.
  show_icp_filing : Bool
  // Which overview cards are folded.
  overview : @conversation_overview.State
  github : @github.State
  // Controlled visibility state for the independent `@terminal.view` component.
  terminal_panel : @terminal.PanelState
  // Monotonic token bumped on root panel open/close and workspace switches so
  // stale `CloseLastTab(op_seq~)` callbacks cannot close a different workspace.
  terminal_panel_op_seq : Int32
  // The archive-discard confirmation, staged when the host refused an
  // archive because the conversation's worktree holds uncommitted changes;
  // confirming retries the archive with force.
  archive_confirm : ArchiveConfirm?
  // Permanent chat deletion has its own explicit confirmation. It never
  // shares the worktree-discard dialog because the data at risk differs.
  // Closed retains the displayed prompt for the native closing transition,
  // without authorizing another deletion.
  delete_confirm : DeleteDialogState
  // The live chat whose delete question is out with the host. Only the
  // answer about this chat may open the confirmation, and only once: an
  // answer overtaken by a later click must not put another chat's dialog
  // under the user's pointer.
  delete_pending : (@interop.ChannelId, ArchiveRecordKey)?
  // Confirmed live and archived deletes still out with the host, one entry
  // per request, keyed by the conversation the user chose. They outlive later
  // clicks, so a deletion the host announces for that conversation or one of
  // its sub-run descendants is known to be this page's own. The host
  // announces every deleted record, so the chosen one's announcement settles
  // its entry; a refusal or a stop settles it otherwise.
  deletes_in_flight : Array[ConfirmedDelete]
  // Controlled sidebar editor for one live conversation title.
  conversation_rename : ConversationRename?
  conversation_fork : ConversationFork?
  fork_focus : ConversationSelection?
  // Immediate sidebar intent. The loaded `active_session` remains separate so
  // an older async snapshot cannot steal highlight or expose stale content.
  selected_conversation : ChatSelection?
  conversation_load_failure : ConversationLoadFailure?
  // The conversation on screen; always present in `conversations` once the
  // startup session rotation lands.
  active_session : String
  // Durable conversation currently being fetched from its host, if any.
  // Sidebar selections can race across devices; only the latest full identity
  // may activate a stored conversation.
  loading_conversation : @interop.ConversationKey?
  // Last token allocated to a transcript snapshot request in this app run.
  // This lives above individual conversations so pruning, archive removal,
  // and reopening cannot reuse a token that an older host reply still carries.
  transcript_request_generation : Int32
  // A page-lifetime namespace lets independent monotonic counters become
  // globally unique identities without making `update` read randomness.
  // Different windows get independent timestamp/random namespaces; replaying
  // the same model remains deterministic.
  page_namespace : String
  submission_sequence : Int32
  // Where the reader left each transcript that has been on screen, keyed by
  // its `TranscriptSlot` key. The transcript component reports it when its
  // conversation leaves the screen and reads it back on return.
  transcript_scroll : @sorted_map.SortedMap[
    String,
    @transcript_component.ScrollPosition,
  ]
  // Every conversation with live client state this app run: the active one,
  // those still running in the background, and those visited and kept for an
  // instant switch back. Copy-on-write, like the transcript arrays.
  conversations : Array[Conversation]
  // The in-app folder picker behind "Add a project"; None while closed.
  project_picker : @project_picker.State?
  // A confirmed add waiting for its registry snapshot; None otherwise.
  pending_project_adoption : ProjectAdoption?
  screen : Screen
  settings_open : Bool
  settings_overview : Bool
  adding_device : Bool
  settings_section : SettingsSection
  archived_chats_query : String
  skills_dialog_open : Bool
  schedules_dialog_open : Bool
  keyboard_shortcuts_open : Bool
  artifact_followup : ArtifactFollowup?
  // Destination identities and history; page data stays in its owning state.
  navigation : AppNavigation
  navigation_initial : String?
  // The Skills page's own state — the registry catalog, the search filter,
  // in-flight actions, the last failure — which only that page can see.
  schedules : SchedulePage
  connectors : @connectors.State
  cloud_connectors : @connectors.State
  skills : @skills.State
  // The focused host's skills library. Root-owned rather than page-owned
  // because the composer's `$` completion reads the same list, which is why
  // it refreshes on connect instead of when the Skills page opens.
  installed_skills : Array[@skills.InstalledItem]
  // The signed-in account's Cloud skills library, mirrored for the same two
  // readers: the Skills page and the Cloud composer's `$` completion.
  cloud_skills : Array[@skills.InstalledItem]
  // Advances only when navigation changes which composer is visible. Local
  // component entries use it to dismiss an old completion menu while keeping
  // each conversation's unsent draft; textarea edits never touch this field or
  // any other part of the root Model.
  composer_context_generation : Int32
  // Closes on context changes, selection, and click-away dismissal.
  select_menu : SelectMenu?
  // The composer consumes ownership moves and retirements in order, including
  // for hidden entries. Archived sessions cannot regain an old local draft
  // when later unarchived.
  composer_entry_changes : Array[@composer.EntryChange]
  // Cmd/Ctrl+P/T unified Quick Open in the native window and browser console.
  // The `quick_open` package owns its search state, monotonic generation, and
  // Host file-search cache; the root shell owns only the controlled open
  // request so overlay z-ordering and modal exclusions stay synchronous.
  quick_open : QuickOpenSession?
  quick_open_seq : Int32
  // Every git probe's request number, minted here rather than per conversation
  // because a conversation archived and reopened is a *new* record, so a
  // counter living on it restarts at zero and hands the old checkout's
  // outstanding replies a number the new one accepts. Kept whole while the
  // frontend runs, it can only ever be spent.
  git_request_generation : Int32
  // Whether the composer's git chip has its details popover open. Global UI
  // for the focused conversation like `quick_open`, not conversation state:
  // only one composer is on screen, and a popover left open across a switch
  // would describe the wrong checkout — which `update` fences, since a
  // keyboard switch produces no click for the dismissal listener to see.
  git_details_open : Bool
  // Every conversation's dock has one state. Selecting a conversation reads
  // its entry without parking or restoring a separate live copy.
  docks : Map[@interop.ConversationIdentity, @dock.DockState]
  // The file subsystem behind the dock's file tabs: the active
  // conversation's file tree and the document table the embedded viewer
  // shows from. Rooted at `conversation_root`; rebuilt when the active
  // conversation changes checkout location variant or concrete root. Owned by the
  // `fileeditor` package; this model only carries its state and routes
  // `FileEditor` messages to it.
  file_panel : @fileeditor.State
  // A saved Changes jump can precede the first Review inventory load.
  pending_review_context : PendingReviewContext?
  // The browser subsystem behind the dock's Browser tabs: per-page address
  // state, keyed by page-global ids that only grow. The pages themselves
  // are native web contents views the desktop host owns.
  preview : @preview.State
  // What the host has been told about the active page's native view (shown
  // id, bounds, geometry signature) and any active element-annotation capture.
  // Owned by the `browser_chrome` subpackage.
  browser_chrome : @browser_chrome.State
  // Transient error toasts, oldest first, and the id the next toast will
  // take. Ids only ever grow, so a toast's auto-dismiss timer can never
  // collide with a later toast.
  notifications : Array[Notification]
  notification_seq : Int32
  // Where the self-update flow stands, from "never checked" through the
  // download to the restart. Owned by the `self_update` subpackage so
  // "checking", "downloading" and "confirming" cannot overlap.
  self_update : @self_update.State
  // The host's relay sign-in mirror (`auth.status` reply / `auth.changed`
  // broadcast), None until the first reply. Desktop-window-only UI.
  account : @protocol.AccountSession?
  // Guest mode includes the local draft before the first send obtains a session.
  is_guest : Bool
  account_epoch : Int32
  account_controls : AccountControls
  remote_access : RemoteAccess?
  // Whether an account read has settled since the page started, so the Cloud
  // home can tell an account it has not heard about from a signed-out one.
  account_checked : Bool
  // The last failure of the Remote access switch, shown in Remote.
  remote_access_error : String?
}

///|
#derive(Eq)
priv struct AccountControls {
  connecting : Bool
  login : AccountLogin?
  error : @account_failure.Failure?
  guest_unavailable : Bool
  deletion : AccountDeletion
  preferences : AccountPreferences
  web_push : @web_push.State
}

///|
fn AccountControls::initial() -> AccountControls {
  {
    connecting: false,
    login: None,
    error: None,
    guest_unavailable: false,
    deletion: Idle,
    preferences: AccountPreferences::empty(),
    web_push: @web_push.State(),
  }
}

///|
/// Presentation of this host's independent remote registration.
/// The current client account is held separately in `Model.account`.
#derive(Eq)
priv struct RemoteAccess {
  connected : Bool
  managed_by_env : Bool
  device_url : String?
}

///|
#derive(Eq)
priv enum AccountLogin {
  Waiting
  Cancelling(connect_pending~ : Bool, cancel_pending~ : Bool)
}

///|
/// Set when the picker's confirm sends `workspace.add`, then settled in two
/// phases because focusing needs two facts that arrive on two channels in
/// either order. The add's own reply is the causal answer to *which*
/// registry row is ours (realpath can respell the picked directory): it
/// fills `resolved`. The fenced registry snapshots own the sidebar list, so
/// the focus itself — activate, fresh chat, scroll into view — waits until
/// a snapshot actually contains the resolved row.
#derive(Eq)
priv struct ProjectAdoption {
  channel : @interop.ChannelId
  // The exact host path sent to `workspace.add`, used to pair its causal
  // reply without routing through URI canonicalization.
  requested : String
  // Frontend identity for matching the canonical registry snapshot.
  picked : @common.Uri
  known : Array[@common.Uri]
  resolved : @common.Uri?
}

///|
/// Frontend-owned configuration for one provider, without credential material.
#derive(Eq)
priv struct ProviderConfig {
  api_url : String?
  has_api_key : Bool
}

///|
/// A host's engine endpoint settings, with key material reduced to presence:
/// the key text never reaches a client — the Settings page only needs
/// presence (placeholder wording, the ready gate).
#derive(Eq)
priv struct HostEndpoint {
  provider : ApiProvider
  providers : @sorted_map.SortedMap[ApiProvider, ProviderConfig]
  followup_behavior : FollowupBehavior
}

///|
/// One `settings.get`/`settings.set` reply (or `settings.changed`
/// broadcast), decoded. The host-local monotonic revision orders concurrent
/// clients' broadcasts and RPC replies.
#derive(Eq)
priv struct HostSettings {
  revision : Int32
  endpoint : HostEndpoint
  // The models the user saved, in the order the host stores them.
  models : Array[@protocol.CustomModel]
  // The default prompt for new chats: `builtin_moonbit_guide` or `custom`,
  // with the host's saved custom text either way.
  prompt_source : String
  custom_prompt : String
}

///|
#derive(Eq)
priv struct QueuedSettingsWrite {
  patch : @protocol.SettingsSetPayload
  key_generation : Int32?
  submitted_draft : CustomModelDraft?
}

///|
/// One device's host-settings mirror for its current bridge connection.
#derive(Eq)
priv struct HostSettingsMirror {
  // The newest authoritative status, its endpoint carrying any optimistic
  // edits made since. `None` until this connection accepts one; every
  // control that edits the settings stays disabled until then.
  current : HostSettings?
  // Only the head is in flight. Its reply supplies the next write's revision.
  // Broadcasts and reads wait in deferred until the queue drains.
  pending : @vector.Vector[QueuedSettingsWrite]
  deferred : HostSettings?
  // Why the last `settings.get` failed, shown with a retry until a status
  // lands.
  error : String?
  // The recovery read after a rejected write must not erase its failure.
  save_error : String?
}

///|
priv enum Msg {
  Init
  // The browser console's account layer (relay session, device roster),
  // routed through `update_console_msg`.
  Console(ConsoleMsg)
  // UI preferences read back from localStorage at startup. Engine endpoint
  // settings are the host's (`HostSettingsLoaded`); only page-local looks
  // live here.
  SettingsLoaded(
    notification_corner~ : String?,
    tree_layout~ : String?,
    theme~ : String?,
    font_size~ : String?,
    fps_overlay_enabled~ : Bool,
    minimal_transcript~ : Bool,
    model~ : String?,
    conversation_approvals~ : String?,
    agent~ : String?,
    openseek_effort~ : String?,
    glm_effort~ : String?,
    openai_oauth_effort~ : String?,
  )
  WorkSidebarLayoutLoaded(WorkSidebarLayout)
  CloudFollowupLoaded(String?)
  // Deliberate actions emitted by the component-local input composer. Raw
  // keystrokes never enter this root message loop.
  CloudAction(@cloud.Msg)
  OpenCloudConversation(account~ : String, session~ : String)
  MobileAction((Model) -> Bool, Msg, (@mobile_shell.Outcome) -> Unit)
  ComposerAction(@composer.Action)
  ComposerReply(@composer.QuoteReply)
  ComposerCommandResult(@composer.CommandResult)
  TranscriptArtifactContextRequested(
    slot~ : String,
    @mention_context.ArtifactSnapshot,
  )
  TranscriptPromptSelected(slot~ : String, prompt~ : String)
  PromptCardSelected(String)
  ArtifactFollowupRequested(
    slot~ : String,
    prompt~ : String,
    title~ : String,
    snapshot~ : @mention_context.ArtifactSnapshot?,
  )
  ArtifactFollowupConfirmed
  ArtifactFollowupDismissed
  // Jump the editor side-panel to a transcript chip's resolved location — a
  // sent message's mention, parsed back out of its `<user_mentions>` envelope,
  // so it carries the location itself rather than a draft index. The path is
  // the envelope's raw text: workspace-relative for chips minted since the
  // panel started recording relative names, possibly absolute in a legacy
  // envelope — the host classifies and resolves it. `range` is the
  // chip's line span (the envelope stores no columns); an annotation chip
  // also carries its comment text, re-shown as an editor bubble over that
  // range.
  JumpToLocation(path~ : String, range~ : @common.Range?, annotation~ : String?)
  // Open unified Quick Open in the requested provider in either shell. The
  // shortcut is the shell's because its capture-phase listener owns every
  // application chord; whether the palette may open at all is a shell question
  // too, since a competing modal or a lost bridge already owns the screen.
  QuickOpenOpen(@quick_open.Provider)
  // Synchronous microtask coordination dispatched to `@quick_open.Controller`
  // in `boot.mbt` whenever the controlled request or active scope changes.
  QuickOpenSync
  // Row accepted or modal dismissed by the self-contained Quick Open component,
  // fenced by the `seq` (and originating checkout `root`) of the active run.
  QuickOpenAccepted(
    seq~ : Int32,
    root~ : @common.Uri?,
    target~ : @quick_open.Accepted,
  )
  QuickOpenDismissed(seq~ : Int32)
  // Every custom select shares one popup state. A toggle can switch directly
  // between controls; dismissal is separate and idempotent so a click can
  // close the menu and continue to its original target.
  ToggleSelectMenu(SelectMenu)
  CloseSelectMenu
  SessionTray(SessionTrayMsg)
  // A pick in the unified model chip, as a `ModelChoice` wire value. Within
  // the visible conversation's own agent it selects that conversation's
  // model; on a composing conversation a cross-agent pick hands the fresh
  // chat to the other agent instead. Either way the pick becomes the default
  // agent and model for new conversations.
  ModelPicked(String)
  Prompt(@prompt.Msg)
  RetryHostSettings
  // Re-read the focused host's provider balance or MoonBit 365 quota.
  RefreshApiBalance
  MaxStepsChanged(String)
  SetupApiKeyChanged(String)
  ProviderChanged(String)
  OpenAIOAuthStartSignIn
  OpenAIOAuthCancelSignIn
  OpenAIOAuthCallbackInputChanged(String)
  OpenAIOAuthSubmitCallback
  OpenAIOAuthSignOut
  OpenAIOAuthRefreshModels
  FollowupBehaviorChanged(String)
  CustomApiUrlChanged(String)
  // The Settings choice of which window corner error toasts pop up in.
  NotificationCornerChanged(String)
  // The Settings choice of where the editor's file tree docks.
  TreeLayoutChanged(String)
  WorkSidebarLayoutChanged(String)
  // A toast's lifetime elapsed; drops it unless a click already did.
  NotificationExpired(Int32)
  // A toast was clicked: dismiss it now.
  DismissNotification(Int32)
  // Self-update subsystem messages (startup/Settings check, download progress,
  // restart confirmation, and host apply reply).
  SelfUpdate(@self_update.Msg)
  // An `auth.status` reply or `auth.changed` broadcast: the host's relay
  // sign-in state moved.
  AccountLoaded(
    Int32,
    Result[@protocol.AccountSession?, @account_failure.Failure],
  )
  GuestLoaded(Int32, @protocol.AccountSession?, @composer.Action?)
  GuestReplaced(Int32, @protocol.AccountSession)
  AccountPreferencesChanged(Bool)
  RetryAccountPreferences
  AccountPreferencesLoaded(Int32, Result[Bool, @cloud_client.Failure])
  // A Cloud skills library read, fenced by the access it was issued with.
  CloudSkillsLoaded(
    @cloud_client.Access,
    Result[Array[@skills.InstalledItem], String],
  )
  CloudSkillsExpired(@cloud_client.Access)
  CloudArtifactExpired(@cloud_client.Access)
  WebPush(@web_push.Msg)
  DeviceAccountExpired(@interop.ChannelId, Int32, String)
  RemoteAccessSet(Bool)
  RemoteStatusLoaded(RemoteAccess)
  // The Remote access Connect button; the flow blocks on a browser
  // round-trip, so the section shows an in-progress state until a
  // finished/failed message settles it.
  RemoteConnectClicked
  // The Cloud home's retry after a failed account read: reads the account
  // again from wherever this page keeps it.
  AccountRetryClicked
  // Cancel browser sign-in and wait for both host operations to settle.
  RemoteCancelClicked
  AccountLoginCancelled(Int32)
  AccountLoginTimedOut(Int32)
  AccountCancelFailed(Int32, @account_failure.Failure)
  AccountCancelFinished(Int32)
  // The account's Sign out button.
  RemoteDisconnectClicked
  AccountDeletion(AccountDeletionMsg)
  // A failed Remote access switch (success arrives as `RemoteStatusLoaded`
  // via the op's reply).
  RemoteAccessSetFailed(String)
  // Proton package metadata returned by the native host.
  AppInfoLoaded(version~ : String, console_url~ : String?)
  OpenSetup
  OpenSettingsOverview
  InvokeSettingsNavigation(NativeSettingsNavigation, SettingsNavigationAction)
  OpenSettingsAt(SettingsSection)
  InvokeSettingsDevice(NativeSettingsDevices, SettingsDeviceAction)
  InvokeSettingsMCP(NativeSettingsMCP, @connectors.Msg)
  CloseSettings
  OpenKeyboardShortcuts
  CloseKeyboardShortcuts
  ToggleKeyboardShortcuts
  ArchivedChatsQueryChanged(String)
  OpenLocalApiSettings
  Navigation(NavigationMsg)
  // The API-setup modal's "Not now" button and its backdrop click.
  DismissApiSetup
  // The API-setup modal's explicit "Done" button once Custom setup is usable.
  FinishApiSetup
  ToggleSidebar
  NewCloudProjectChat(String, String)
  EditCloudProjectName(@project.Id?)
  CloudProjectNameChanged(String)
  RequestCloudProjectDelete(@project.Id)
  // Sidebar conversation pins restored at startup or toggled from a row menu.
  PinnedConversationsLoaded(Array[String])
  ConversationPinToggled(String, Bool)
  // A Settings selection fixes the page to Light or Dark and persists it.
  ThemeChanged(String)
  LanguageLoaded(@i18n.Preference?, Array[String])
  LanguageChanged(String, Array[String])
  SystemLanguagesChanged(Array[String])
  LanguageStorageFailed(String)
  FpsOverlayChanged(Bool)
  MinimalTranscriptChanged(Bool)
  // A Settings selection changes the shared app/editor/terminal type scale.
  FontSizeChanged(String)
  FontSizeAdjusted(Int32)
  // The window was resized; `width` decides the narrow (phone) layout.
  ViewportResized(width~ : Int32)
  // The native window gained or lost OS focus. This is deliberately distinct
  // from the selected device channel stored in `Model.focused`.
  WindowFocusChanged(Bool, at_ms~ : Double)
  // The browser document moved between foreground and background visibility.
  PageVisibilityChanged(hidden~ : Bool, at_ms~ : Double)
  TestApiConnection(String?)
  ApiConnectionProbed(Int32, @protocol.ApiConnectionProbeReply)
  SaveApiKey
  CustomModel(CustomModelMsg)
  OpenSchedules
  CloseSchedules
  SchedulePage(SchedulePageMsg)
  OpenSkills
  CloseSkills
  InvokeSkillsToolbar(@skills.ToolbarPage, String)
  // Everything the Skills page does with itself once it is open.
  Connectors(@connectors.Msg)
  RefreshConnectors
  CloudConnectors(Int32, @connectors.Msg)
  Skills(@skills.Msg)
  Send
  UserQuestions(
    channel~ : @interop.ChannelId,
    connection_generation~ : Int32,
    @user_questions.Msg,
  )
  // A decision that never reached the engine: the bridge call failed, or the
  // host had no live engine to hand it to. Restores the card's buttons, since
  // nothing else will — a settlement only follows a decision that arrived, and
  // the question behind it has no deadline. Addressed exactly, so a stale
  // failure cannot unlock a newer question.
  ApprovalAnswerFailed(
    channel~ : @interop.ChannelId,
    session~ : String,
    id~ : String,
  )
  NewChat
  NewChatRequested
  TranscriptLinkOpened(slot~ : String, path~ : String)
  TranscriptLocationOpened(slot~ : String, @mention_context.Target)
  // The channel is captured when rotation is requested, so a focus move can
  // fence the delayed id instead of activating it on the newly focused host.
  SessionRotated(@interop.ConversationKey)
  // Open a conversation on one device's explicit channel, selecting that
  // channel first when it differs from the current one.
  OpenSession(@interop.ChannelId, String)
  OpenSessionIn(@interop.ChannelId, String, @common.Uri)
  RetrySelectedConversation
  // Open a conversation on the channel already focused. A transcript link has
  // only a session id to go on — the child session a sub-run tool card names
  // belongs to the same device as the transcript that names it — and the
  // component is built once, before any model exists to read a channel from.
  OpenSessionHere(String)
  UserMessageEditRequested(
    slot~ : String,
    sequence~ : Int32,
    draft~ : @composer.Draft,
  )
  ForkRequested(slot~ : String, through~ : Int32)
  ForkCompleted(
    ConversationFork,
    Result[@protocol.SessionForkReply, String],
    fresh_session~ : String,
  )
  // Open a row from the archived index. Its workspace is part of the row's
  // durable placement and selects the archived twin without restoring it.
  OpenArchivedSession(
    @interop.ChannelId,
    session~ : String,
    workspace~ : @common.Uri,
  )
  // The user clicked the system notification posted through Proton's
  // notification extension: open the owning local run or Cloud conversation.
  // The native extension brings the window forward before emitting the click.
  NotificationClicked(run_id~ : String)
  // A clicked push notification's path, on this page; it opens like a link
  // and closes any dialog covering the conversation.
  NotificationLinkOpened(String)
  // A host-side action with no conversation of its own (opening a non-text
  // path in the system app, opening an external URL, launching an app) failed:
  // pops an error toast.
  HostActionFailed(String)
  // The export is already durable, but its default system application could
  // not be opened. The saved path remains useful in the transient toast.
  SessionSearch(@session_search.Msg)
  SessionSearchBodyLoaded(
    channel~ : @interop.ChannelId,
    generation~ : Int32,
    result~ : Result[@protocol.SessionSearchReply, @interop.BridgeProblem],
  )
  ShareFile(String)
  PreviewOpenRequested(@protocol.PreviewOpenRequest)
  OpenNextPreview
  PreviewFile(String)
  CloudFilePreviewCreated(
    owner~ : @interop.ConversationIdentity,
    auth_epoch~ : Int32,
    result~ : Result[String, @fileeditor.Failure],
  )
  DownloadFile(String)
  OpenExport(@interop.ChannelId, @protocol.SessionExportPayload)
  OpenCloudTranscriptChild(@interop.ConversationIdentity, String)
  CloudSubagentsLoaded(
    Int32,
    Result[Array[@transcript.TranscriptItem], @cloud_client.Failure],
  )
  CloudSubagentMarkdown(Int32)
  CloudSubagentLink(String)
  CloseCloudSubagents
  OpenCloudExport
  OpenSessionImport(@interop.ChannelId, @common.Uri)
  OpenCloudImport
  GithubImport(GithubPickerMsg)
  SessionImport(@session_import.Msg)
  ExportDialog(@export_dialog.Msg)
  FileShareDialog(@export_dialog.Msg)
  OpenDownloads
  OpenAddDevice
  CloseAddDevice
  Downloads(@downloads.Msg)
  // A safe external anchor was clicked in the Proton page. The document-level
  // capture listener emits this for both Rabbita transcript links and the
  // editor hover's foreign DOM; browser pages keep native new-tab behavior.
  ExternalLinkClicked(String)
  // Open the in-app folder picker against one device's host (browsing starts
  // at that host's home directory), selecting its channel first if needed.
  Ssh(SshMsg)
  PickProject(@interop.ChannelId)
  // The Cmd/Ctrl+O chord: open the folder picker for the focused device. A
  // no-op while the picker is already open, so a repeat chord cannot yank
  // the listing back to the home directory mid-navigation.
  AddProjectRequested
  // One picker-package message: navigation, a listing reply, a failure, or
  // a confirm/close. The shell intercepts the confirm's picked directory.
  ProjectPicker(@project_picker.Msg)
  // Detach a project from one device: only the registry entry goes
  // away — the directory and the sessions inside it stay, so re-adding
  // restores them.
  RemoveProject(@interop.ChannelId, @common.Uri)
  // Drag-reorder a project relative to a sibling on the same device.
  ReorderProject(
    @interop.ChannelId,
    @common.Uri,
    @common.Uri,
    @project.DropPlacement,
  )
  // Open settings without replacing the current conversation or page.
  OpenWorkspaceSettings(@interop.ChannelId, @common.Uri)
  CloseWorkspaceSettings
  // The workspace settings dialog's launch-mode select. Carries the raw
  // select value ("local" | "worktree"); update decides what it means.
  WorkspaceDefaultModeChosen(@interop.ChannelId, @common.Uri, String)
  // Whether new or repaired worktrees for this workspace populate the
  // top-level submodules initialized in the main checkout.
  WorkspaceSubmodulesChosen(@interop.ChannelId, @common.Uri, String)
  // Hard bound for that submodule checkout, in seconds. Update accepts only
  // the values rendered by the workspace settings select.
  WorkspaceSubmoduleTimeoutChosen(@interop.ChannelId, @common.Uri, String)
  // Start a fresh conversation in a device's project, selecting its explicit
  // channel first if needed. `None` leaves the device's own selection alone.
  NewChatIn(@interop.ChannelId, @common.Uri?)
  // The archive-discard dialog's two exits: retry the archive with force
  // (discarding the worktree's uncommitted changes), or stand down.
  ConfirmArchiveDiscard
  CancelArchiveDiscard
  // Archive a conversation on its device: the host moves its durable
  // record into the store's `archived` twin and the sidebar moves the row
  // under the Archived group.
  ArchiveSession(@interop.ChannelId, String)
  // Restore an archived conversation into its device's live list.
  UnarchiveSession(@interop.ChannelId, String)
  // Ask for, confirm, or cancel permanent deletion of a live or an archived
  // conversation. An archived row stages its confirmation at once; a live
  // row first asks the host what goes with it (`DeleteChecked`). The
  // confirmation's display title comes from the listed record itself.
  DeleteSession(@interop.ChannelId, ArchiveRecordKey, ConversationRecord)
  ConfirmDeleteSession
  DeleteCloudSession(account~ : String, session~ : String)
  CancelDeleteSession
  ConversationRenameRequested(
    id~ : @conversation.Id,
    label~ : String,
    scope~ : String?,
  )
  ConversationRenameEdited(
    id~ : @conversation.Id,
    edit~ : @conversation.RenameEdit,
  )
  ConversationRenameSucceeded(@conversation.Id)
  ConversationRenameFailed(
    id~ : @conversation.Id,
    message~ : ConversationRenameFailure,
  )
  // The host's dark-mode preference changed. It updates the palette only while
  // no explicit Light/Dark choice has been saved.
  ColorSchemeChanged(Bool)
  // A local path in the transcript was clicked. Files and directories in the
  // conversation checkout stay in the right panel; other existing paths may
  // use the system opener. Each click spends a generation before the
  // asynchronous request, so only the newest click may steer the panel.
  OpenFile(String)
  // Open an explicit Cloud workspace resource URI from a workspace-scoped UI
  // surface (such as the file tree context menu) without rerouting
  // `scratch/artifact/` paths to the session artifact store.
  OpenWorkspaceFile(String)
  // Show a transcript file reference in this Desktop's file manager. The menu
  // exposes this only for a local checkout; resolution still stays host-side
  // so relative paths and editor-position suffixes match `OpenFile` exactly.
  RevealFile(String)
  // The host chooses the viewer; the frontend retains the navigation context.
  OpenPathResolved(FileOpenContext, @protocol.OpenPathReply)
  // Show or hide the conversation overview, and the stored choice read back
  // at startup.
  ToggleOverview
  InvokeChatHeader(NativeChatHeader, ChatHeaderAction)
  OverviewLoaded(Bool)
  FoldedProjectsLoaded(Array[String])
  ProjectFoldToggled(String, Bool)
  MoonBit365PrivacyNoticeLoaded(Bool)
  Overview(@conversation_overview.Msg)
  // Clicks away from a transient menu, one per menu, and Back on a narrow
  // layout's overlays. Each is separate from its toggle on purpose: a
  // dismissal must never reopen what it closed.
  CloseGitDetails
  CloseSidebar
  CloseOverview
  CloseRightPanel
  // The transcript component reports where its reader was as it leaves the
  // screen; the root remembers it for the conversation's next visit.
  TranscriptLeft(slot~ : String, scroll~ : @transcript_component.ScrollPosition)
  TranscriptLoadOlder(String)
  TranscriptReviewChangesOpened(
    slot~ : String,
    selection~ : @mention_context.ReviewChanges,
  )
  // The right panel renders these root-owned values and reports only user
  // actions. Keeping the transitions here avoids a component mirror and a
  // second message that writes the same visibility back into the root.
  ToggleRightPanel
  ToggleRightPanelMenu
  ToggleRightPanelExpanded
  CloseRightPanelMenu
  DockTabMenuChanged(Bool)
  // Close a selection through ordinary teardown; All keeps the launcher open.
  CloseDockTabs(@dock.CloseSelection)
  // The right panel's strip messages (panel toggle, tab activate/close),
  // routed to the `dock` package's pure strip machine; this update then
  // drives the content subsystems from the transition (see the `Dock` arm).
  Dock(@dock.Msg)
  // The browser subsystem's pure messages: address drafts and the host's
  // `browser.event` view events, routed to the `preview` package.
  Preview(@preview.Msg)
  // Native browser toolbar, pane placement, and element annotation messages,
  // routed to the `browser_chrome` subpackage.
  Browser(@browser_chrome.Msg)
  // Native desktop window controls (maximize/restore, DevTools, close),
  // routed to `browser_chrome`'s ordered local command lane.
  Window(@browser_chrome.WindowMsg)
  // The dock launcher's rows: open a blank Browser tab, or open the shared
  // Explorer picker on Files, Changes, or Search. Every row closes the `+`
  // menu; all inventories share this one shell transition.
  BrowserTabRequested
  // The host asks for a Browser tab in one conversation's strip, on behalf
  // of that conversation's agent (`browser.event` kind `open_requested`).
  // The page allocates the tab, as it does every tab, and names `request`
  // in the `browser.open` that creates the view.
  CloudQuestions(
    account~ : String,
    session~ : String,
    task~ : String,
    @user_questions.Msg,
  )
  CloudBrowserOpenRequested(
    account~ : String,
    request~ : String,
    session~ : String,
    url~ : String,
  )
  BrowserOpenRequested(request~ : String, session~ : String, url~ : String)
  ExplorerRequested(@fileeditor.ExplorerMode)
  // Open the Workflows tab in the right panel.
  WorkflowsRequested
  JobsRequested
  GithubRequested
  Github(@github.Msg)
  Jobs(@jobs.Msg)
  Changes(@session_changes.Msg)
  CloseActiveDockTab
  // The file subsystem's own messages (tree, viewer, diagnostics,
  // comments), normally routed to the `fileeditor` package's update. The root
  // intercepts messages that cross package ownership: comments become
  // composer chips, file/navigation selections update the dock strip, and a
  // `LanguageRequestFailed` uses the app-owned toast rail.
  FileEditor(@fileeditor.Msg)
  // A large semantic-search selection is materialized only while preparing a
  // send. The reply identifies the pending snapshot; later composer edits
  // cannot change the captured draft or action stored in that snapshot.
  SemanticSelectionMaterialized(
    owner~ : @interop.ConversationKey,
    submission_id~ : String,
    artifact~ : @mention_context.SemanticSearchArtifact,
  )
  SemanticSelectionMaterializationFailed(
    owner~ : @interop.ConversationKey,
    submission_id~ : String,
    message~ : String,
  )
  // Terminal UI, host notifications, and xterm callbacks share one root-owned
  // state machine.
  ToggleTerminal
  TerminalPanelAction(@terminal.PanelAction)
  TerminalCommand(@terminal.Command)
  TerminalCommandFinished(
    shell~ : String,
    exit_code~ : Int32?,
    output~ : String,
    truncated~ : Bool,
  )
  TerminalCommandNotStarted(shell~ : String, message~ : String)
  TerminalInputFailed(message~ : String)
  /// Run `!` command `id` in a terminal tab of its conversation's workspace.
  /// `attempt` counts the retries while that checkout is still loading.
  RunShellCommand(
    channel~ : @interop.ChannelId,
    session~ : String,
    id~ : String,
    expected_worktree~ : String?,
    attempt~ : Int32,
  )
  /// `!` command `id` never ran — its worktree or its terminal could not be
  /// set up — so it goes back to the composer with `message`.
  ShellNotStarted(
    channel~ : @interop.ChannelId,
    session~ : String,
    id~ : String,
    message~ : String,
  )
  // A message produced by one device channel's connection — its lifecycle,
  // its notification stream, and every reply fenced by its connection
  // generation — tagged with the channel it came from.
  FromDevice(@interop.ChannelId, DeviceMsg)
}

///|
/// Everything one device channel's connection can tell the app: its
/// lifecycle, its notification stream, and every reply fenced by its
/// connection generation. Root `Msg` carries these as
/// `FromDevice(channel, ...)`; messages that back page-global or
/// focused-scoped state stay on `Msg` itself.
priv enum DeviceMsg {
  ScheduledSessionChecked(String, ScheduleCheck)
  PreviewRequested(@protocol.PreviewOpenRequest)
  QuestionsChanged(@protocol.UserQuestionSnapshot)
  ApprovalsChanged(ApprovalMirror)
  BridgeReady
  BridgeUnavailable(String)
  // `agent.connected` named another `HostProtocolRevision`, or none.
  HostMismatched
  // The channel's WebSocket closed (or failed to open). The handler counts
  // the loss and schedules `ReconnectDue`, making the model's device list
  // the single authority over which reconnect loops keep running. The epoch
  // rejects a callback queued by an earlier occupant of the same device id.
  ChannelDown(websocket_epoch~ : Int32)
  // A scheduled reconnect attempt came due. Dropped harmlessly when the
  // device was removed, re-added, or already advanced to a newer attempt.
  ReconnectDue(websocket_epoch~ : Int32, attempt~ : Int32)
  // A file-panel-scoped host push (`fs.changed`, `fs.watch_failed`,
  // `lsp.diagnostics`),
  // stamped with its channel: the panel serves the focused conversation,
  // so a background device's filesystem noise is dropped at the arm.
  FilePanel(@fileeditor.Msg)
  // The host's settings, from a `settings.get` reply or a peer client's
  // edit broadcast as `settings.changed`. Applied only while no local write
  // is in flight — see `HostSettingsMirror::pending`.
  HostSettingsLoaded(HostSettings, connection_generation~ : Int32?)
  HostSettingsLoadFailed(String, connection_generation~ : Int32)
  // A `settings.set` this client sent came back with the post-write state.
  HostSettingsApplied(HostSettings, connection_generation~ : Int32)
  // A `settings.set` this client sent failed; the message pops as a toast.
  HostSettingsSaveFailed(String, connection_generation~ : Int32)
  // Authoritative OpenAI OAuth status from `openai_auth.*` RPCs or
  // `openai_auth.changed` broadcasts (`request_generation=None`).
  OpenAIOAuthStatusLoaded(
    @protocol.OpenAIOAuthStatusPayload,
    connection_generation~ : Int32?,
    request_generation~ : Int32?,
  )
  OpenAIOAuthActionFailed(
    String,
    connection_generation~ : Int32,
    request_generation~ : Int32,
  )
  // A `settings.balance` reply (or its transport failure, folded into
  // `BalanceFailed`); only the newest request's reply is applied.
  ApiBalanceLoaded(@protocol.ApiBalanceReply, request~ : Int32)
  // A `skills.installed` reply is channel-scoped just like the invalidation
  // that prompted it. Only the currently focused host may replace the
  // page's library mirror.
  InstalledSkillsLoaded(
    Array[@skills.InstalledItem],
    builtin_errors~ : Array[@protocol.BuiltinSkillError],
  )
  InstalledSkillsFailed(String)
  // Another client changed this host's library; the focused client re-reads
  // it so the Skills page and `$` completion share the new contents.
  SkillsChanged
  // The steer RPC failed before its outcome was known. Whether the host took
  // it is unknowable here, so the queue entry ends rather than being guessed
  // at.
  SteerUndelivered(
    session~ : String,
    submission_id~ : String,
    text~ : String,
    run_id~ : String,
  )
  // The host definitively returned `steered:false`; no canonical User can
  // follow, so the queue entry retires and its draft comes back. The text is
  // not carried: the entry holds the draft to restore, and without an entry
  // this client did not send it and must not put another client's text in
  // this composer.
  SteerRejected(session~ : String, submission_id~ : String, run_id~ : String)
  QueueAccepted(
    session~ : String,
    action~ : @protocol.QueueAction,
    run_id~ : String,
  )
  QueueEditRejected(
    session~ : String,
    id~ : String,
    run_id~ : String,
    message~ : String,
  )
  QueueAddRejected(session~ : String, submission_id~ : String, run_id~ : String)
  QueueSteerRejected(
    session~ : String,
    submission_id~ : String,
    run_id~ : String,
    message~ : String,
  )
  // The addressed run was already absent when Stop reached the host. This is
  // success for the user's intent, but no future Finished notification can
  // retire a stale local Cancelling phase, so the reply itself must do it.
  CancelNotOpen(run_id~ : String)
  // A cancellation that could not be delivered must put the exact run back
  // into a stoppable phase. A lifecycle resync follows in case the response
  // failed after the run independently ended.
  CancelFailed(run_id~ : String, message~ : String)
  SessionsLoaded(
    Array[@transcript.SessionListItem],
    connection_generation~ : Int32,
    request_generation~ : Int32,
  )
  SessionsPartiallyLoaded(
    Array[@transcript.SessionListItem],
    failed_workspaces~ : Array[@common.Uri],
    message~ : String,
    connection_generation~ : Int32,
    request_generation~ : Int32,
  )
  SessionsFailed(
    message~ : String,
    connection_generation~ : Int32,
    request_generation~ : Int32,
  )
  // The host's identity-bearing `session.changed` broadcast. Archive changes
  // invalidate that exact live target immediately; rename and every placement
  // change re-read both sidebar lists for their durable contents.
  SessionsChanged(
    change~ : String,
    key~ : ArchiveRecordKey,
    fresh_session~ : String?,
  )
  SessionLoaded(
    session~ : String,
    user_submissions~ : Array[String],
    items~ : Array[@transcript.TranscriptItem],
    watermark~ : Int32,
    goal~ : @transcript.GoalStanding?,
    goal_markers~ : Array[(Int32, @transcript.GoalMarker)],
    prediction~ : @wire.PredictionRecord?,
    generation~ : Int32,
  )
  // A foreground stored-session read failed. Generation guards stale replies;
  // bounded retries keep the selection pending before final failure is shown.
  SessionLoadFailed(session~ : String, message~ : String, generation~ : Int32)
  // A background re-read of a conversation's durable record (a commit-gap
  // resync, or a reload for a foreign run): same data as `SessionLoaded`,
  // but it never activates the conversation or steals the screen.
  SessionRefreshed(
    session~ : String,
    user_submissions~ : Array[String],
    items~ : Array[@transcript.TranscriptItem],
    watermark~ : Int32,
    goal~ : @transcript.GoalStanding?,
    goal_markers~ : Array[(Int32, @transcript.GoalMarker)],
    prediction~ : @wire.PredictionRecord?,
    generation~ : Int32,
  )
  // A background re-read failed. The generation identifies the exact read,
  // so an old failure cannot stop a newer one.
  SessionRefreshFailed(session~ : String, generation~ : Int32)
  // The host's `session.event` broadcast: one durably committed store event.
  // Together with `session.load` snapshots these are the transcript's only
  // durable sources; the live `agent.event` stream is lifecycle/stream state.
  PredictionReceived(session~ : String, prediction~ : @wire.PredictionRecord)
  SessionCommitted(
    session~ : String,
    sequence~ : Int32,
    // The commit's own store stamp, kept on the message so a turn dates
    // itself the moment it lands rather than only after the next reload.
    ts~ : Double?,
    item~ : @protocol.SessionItem,
    // The durable store root the host read this commit from — the store
    // half of the session's identity.
    session_root~ : @common.Uri,
  )
  // The host's `subrun.progress` broadcast: a running sub-run advanced. Not
  // durable and not lifecycle — the raw stream's brackets own the sub-run's
  // start and end, and this only refreshes what it is doing in between.
  SubrunProgressed(
    id~ : String,
    session~ : String,
    steps~ : Int32,
    activity~ : String,
  )
  // The host's `workflow.entry` broadcast: one resolved call of a workflow a
  // snippet is running, read from the run's journal. Routed to the parent
  // conversation by the entry's own session, like sub-run progress.
  WorkflowEntryArrived(@interop.ChannelId, @workflow.Entry)
  // The registered projects — the reply to `workspace.list`. Both
  // generations are required: reconnect rejects a dead socket, while request
  // generation rejects an older reply from the current connection.
  ProjectsLoaded(
    Array[@common.Uri],
    conversation_workspace~ : @common.Uri?,
    chat_root~ : Result[@common.Uri, String]?,
    connection_generation~ : Int32,
    request_generation~ : Int32,
  )
  ConversationDirectoryLoaded(
    session~ : String,
    generation~ : Int32,
    ConversationDirectory,
  )
  ProjectsLoadFailed(
    message~ : String,
    connection_generation~ : Int32,
    request_generation~ : Int32,
  )
  // The host's canonical post-commit registry broadcast. Every client adopts
  // the same list in durable write order and invalidates older list replies.
  ProjectsChanged(Array[@common.Uri], chat_root~ : Result[@common.Uri, String]?)
  // Our own `workspace.add`'s reply: the canonical list right after the
  // commit, produced under the registry lock. `added` echoes the request's
  // directory, pairing the reply with the confirm that sent it — a reply
  // for a superseded confirm must not resolve the current pending. It only
  // resolves identity and never touches the fenced list state; an empty
  // list means the reply could not be read as resources.
  ProjectAddCommitted(added~ : String, paths~ : Array[@common.Uri])
  ProjectFailed(String)
  ProjectReorderFailed(
    message~ : String,
    connection_generation~ : Int32,
    request_generation~ : Int32,
  )
  // One workspace's desktop-owned settings — the reply to
  // `workspace.settings_get`, fenced per workspace like `WorktreesLoaded`.
  // A failed read dispatches nothing and keeps the Local default everywhere.
  WorkspaceSettingsLoaded(
    workspace~ : @common.Uri,
    worktree_mode~ : Bool,
    checkout_submodules~ : Bool,
    submodule_checkout_timeout_seconds~ : Int32,
    connection_generation~ : Int32,
    request_generation~ : Int32,
  )
  // The post-commit `workspace.settings_changed` broadcast for one
  // workspace: every client adopts the committed state in write order.
  WorkspaceSettingsChanged(
    workspace~ : @common.Uri,
    worktree_mode~ : Bool,
    checkout_submodules~ : Bool,
    submodule_checkout_timeout_seconds~ : Int32,
  )
  // The result of this client's write, paired with the connection and request
  // that issued it. Settings data still arrives through the commit broadcast.
  WorkspaceSettingsSaveFinished(
    workspace~ : @common.Uri,
    connection_generation~ : Int32,
    request_generation~ : Int32,
    result~ : Result[Unit, String],
  )
  // One workspace's worktree registry — the reply to `worktree.list`, with
  // the same two-generation staleness fence as `ProjectsLoaded`.
  WorktreesLoaded(
    Array[WorktreeRow],
    workspace~ : @common.Uri,
    connection_generation~ : Int32,
    request_generation~ : Int32,
  )
  // A failed list leaves that workspace's placement unresolved. Carry both
  // generations so a dead connection or an older request cannot surface a
  // stale error after a newer snapshot or broadcast has already arrived.
  WorktreesFailed(
    workspace~ : @common.Uri,
    connection_generation~ : Int32,
    request_generation~ : Int32,
    message~ : String,
  )
  // The post-commit `worktree.changed` broadcast for one workspace.
  WorktreesChanged(Array[WorktreeRow], workspace~ : @common.Uri)
  // A `worktree.create` this client asked for succeeded mid-chain: bind
  // the composing conversation to the new environment (the start request
  // follows inside the same command).
  WorktreeCreated(workspace~ : @common.Uri, name~ : String, session~ : String)
  // An archive was refused because the conversation's worktree holds
  // uncommitted changes; the client stages the discard-confirmation dialog.
  ArchiveNeedsForce(
    session~ : String,
    refusal~ : @protocol.ArchiveNeedsForceReply,
  )
  // The host's account of what deleting one live conversation removes
  // besides its record: the answer to the check a Delete click sends, or a
  // delete that stopped because more would go than its request agreed to.
  // Either way it stages the confirmation that states exactly that.
  DeleteChecked(key~ : ArchiveRecordKey, checkout~ : @protocol.CheckoutRemoval?)
  // A confirmed delete the host stopped because more would go than it agreed
  // to. That request is over; the checkout it names stages the next dialog.
  DeleteStopped(key~ : ArchiveRecordKey, checkout~ : @protocol.CheckoutRemoval)
  // The archived conversations — the reply to `archived_sessions` and to a
  // successful `archive_session`/`unarchive_session` alike.
  ArchivedLoaded(
    Array[@transcript.SessionListItem],
    connection_generation~ : Int32,
    request_generation~ : Int32,
    fresh_session~ : String,
  )
  ArchivedFailed(
    message~ : String,
    connection_generation~ : Int32,
    request_generation~ : Int32,
  )
  // The successful delete reply names the identity it removed and a fresh
  // send target, so it can tombstone and leave an active deleted record even
  // when the broadcast arrives later.
  ArchivedDeleted(
    key~ : ArchiveRecordKey,
    sessions~ : Array[String],
    items~ : Array[@transcript.SessionListItem],
    connection_generation~ : Int32,
    request_generation~ : Int32,
    fresh_session~ : String,
  )
  ArchiveFailed(String)
  // A refused delete. `deleting` names the confirmed delete it ends; a
  // refused check ends none.
  DeleteFailed(String, deleting~ : ArchiveRecordKey?)
  // A rebuild of a missing worktree failed. The canonical rows still arrive
  // as `worktree.changed`, so this only reports the refusal.
  WorktreeFailed(String)
  // A `workspace_branch` reply: the git branch of `session`'s workspace —
  // `Some("")` when it is not a repository, `None` when the probe failed or
  // answered unintelligibly — and how much uncommitted work sits on it.
  // `generation` is the probe that asked; an older one's answer is discarded.
  // `base_hint` is the baseline that probe was given, carried back rather than
  // remembered: it says what the diffstat in the same message measures from.
  BranchLoaded(
    session~ : String,
    branch~ : String?,
    diffstat~ : DiffStat?,
    generation~ : Int32,
    base_hint~ : String?,
  )
  // A `git.pull_request` reply. `generation` is which request this answers,
  // and is what matches it to the probe waiting for it; `branch` is the one
  // that request was issued against, kept for the label when the host reports
  // none; `queried` is the branch the host actually read from `HEAD`, and is
  // what the answer gets labelled with — the checkout can move between the
  // two. A failed lookup arrives here too, with nothing in it, so the
  // conversation never stays wedged waiting for an answer that will not come.
  PullRequestLoaded(
    session~ : String,
    branch~ : String,
    generation~ : Int32,
    queried~ : String?,
    pull_request~ : PullRequest?,
    compare_url~ : String?,
  )
  // The host accepted a prompt: `session` routes the event to its
  // conversation, and everything after a `started` routes by `run_id`.
  Started(
    run_id~ : String,
    session~ : String,
    model~ : @deepseek.Model,
    max_steps~ : Int32,
    session_root~ : @common.Uri?,
    submission_id~ : String?,
  )
  // One complete `agent.runs` reply. Replayed starts and the negative-set
  // frontier must be accepted or rejected together at one connection
  // generation; dispatching its rows separately would let a stale reply
  // resurrect a run after a later BridgeReady already resynced it away.
  RunsLoaded(
    approval_generation~ : Int32,
    runs~ : Array[RecoveredRun],
    settled~ : Array[RecoveredSettlement],
    // Permission questions the host's engines are still blocked on. A card
    // this page rendered before a reload is gone with the page, and nothing
    // in the durable record can bring it back — so a rejoining client is
    // handed the standing question rather than watching a run that never
    // moves.
    approvals~ : Array[RecoveredApproval],
    live~ : Array[String],
    frontier~ : Array[RunSnapshotFrontier],
    connection_generation~ : Int32,
  )
  // The complete in-flight run set, from an `agent.runs` resync. Any
  // conversation still showing an open run this set lacks ended while the
  // client was away — its terminal event is gone for good (reconnect =
  // resync; transients are not replayed), so this is what closes it.
  RunsSettled(live~ : Array[String], frontier~ : Array[RunSnapshotFrontier])
  // A stream event from an engine. The run id is `None` for events emitted
  // before any run of the engine process's lifetime. `session` is the
  // conversation the host stamped on it: idle events (the compaction
  // lifecycle, background notices) route
  // by it, because a conversation compacted before its first prompt of this
  // app-lifetime has no run id to match.
  JobsChanged(String)
  // The host saved a new list of this session's attached pull requests and
  // branches.
  ArtifactsChanged(String)
  // Result of re-reading a session's attached artifacts for sidebar PR badges.
  SessionArtifactsSynced(
    session~ : String,
    Result[@protocol.SessionArtifacts, String],
  )
  Engine(String?, @wire.Event, session~ : String)
  // The exact local start request returned its run result. `accepted` is the
  // prompt's ownership receipt and can recover a Started notification lost on
  // the same connection; any other status leaves delivery unconfirmed. A
  // reply that returns always names the run it opened.
  StartResponded(
    session~ : String,
    submission_id~ : String,
    run_id~ : String,
    status~ : String,
    exit_code~ : Int32,
  )
  // The response path failed before host acceptance was knowable. Nothing
  // guesses on the client's behalf: the prompt in flight settles and a reload
  // shows what the record actually holds.
  StartUndelivered(
    session~ : String,
    submission_id~ : String,
    message~ : String,
  )
  // The host definitively refused this exact request. Restore its draft and
  // retire the prompt in flight immediately.
  StartRejected(session~ : String, submission_id~ : String, message~ : String)
  // `worktree.create` failed before `agent.start` was sent. Restore the draft
  // like StartRejected, but report this recoverable setup failure as a toast
  // rather than putting an agent-style error in the transcript.
  WorktreeSetupFailed(
    session~ : String,
    submission_id~ : String,
    message~ : String,
  )
  // A host error without a run (`run_id` is `None` — a pre-run failure)
  // belongs to whatever conversation the user is looking at; `diagnostics`
  // is stderr worth appending, when the host captured any. With a run,
  // `exit_code` distinguishes a local process-exit diagnostic from semantic
  // agent failures that already have a durable terminal commit.
  Error(
    run_id~ : String?,
    message~ : String,
    diagnostics~ : String?,
    exit_code~ : Int32?,
  )
  // Transport delivery is separate from native command completion.
  SessionCommandDelivered(
    session~ : String,
    id~ : String,
    command~ : @wire.Command,
    delivery~ : @engine_session.Delivery,
    message~ : String?,
  )
  // `answer` accompanies normal success and context yield (where it is
  // continuation guidance); other terminal statuses carry none.
  Finished(run_id~ : String, status~ : String, answer~ : String?)
  // A failed command's process reached EOF after lifecycle was already
  // settled. This is only the exact durable boundary, never a second finish.
}

///|
/// Empty record before any worktree binding has been loaded.
fn empty_conversation(
  channel : @interop.ChannelId,
  session_id : String,
  project : @common.Uri,
  model~ : @deepseek.Model = Deepseek(V4Pro),
  reasoning? : @protocol.Thinking,
  reasoning_effort? : String,
  system_prompt? : String,
) -> Conversation {
  {
    device: channel,
    session_id,
    schedule_check: Idle,
    record: LiveRecord,
    checkout: project_checkout(project),
    worktree: LocalCheckout,
    engine_model: model,
    reasoning,
    reasoning_effort,
    system_prompt,
    task: "",
    images: [],
    mentions: [],
    pdf_manual_edits: [],
    composer_draft_present: false,
    workflows: [],
    run: NoRun(ended=None),
    last_run_id: None,
    excerpt_bumped_run: None,
    controls: @engine_session.State::empty(),
    unseen_finish: false,
    run_started_ms: None,
    branch: None,
    diffstat: None,
    diffstat_hint: None,
    branch_generation: 0,
    pull_request: None,
    pull_request_generation: 0,
    turn: RunState::empty(),
    pending_steers: [],
    queued_inputs: [],
    queue_edit: None,
    pending_approval: None,
    pending_prompt: None,
    prompt_previews: [],
    seen_user_submissions: [],
    pending_semantic_submission: None,
    messages: [],
    watermark: 0,
    prediction: None,
    sync: Synced,
    shell_commands: [],
  }
}

///|
/// Headless test runtimes have no document and default to visible.
fn document_hidden() -> Bool {
  guard @interop.js_prop(@js.globalThis, "document") is Some(document) else {
    return false
  }
  @interop.js_prop(document, "hidden")
  .map(value => value.cast())
  .unwrap_or(false)
}

///|
/// `desktop` is whether this page runs inside the proton window rather than
/// as a browser console: one bundle serves both, and `main` reads the
/// difference once from the bridge the host installs before any page script.
fn initial_model(
  desktop~ : Bool,
  local_console~ : Bool = false,
  android~ : Bool = false,
  mobile~ : Bool = false,
  native_sidebar~ : Bool = false,
  is_apple~ : Bool = false,
  domestic_site~ : Bool = @cloud_client.domestic_site,
) -> Model {
  // Read once here (main runs before the first render); afterwards the
  // resize subscription keeps the flag current through `ViewportResized`.
  // No window (a headless test runtime) reads as the wide layout.
  let narrow = match @interop.viewport_width() {
    Some(width) => !document_hidden() && width > 0 && width <= NarrowBreakpoint
    None => false
  }
  // The device a Connect page first works on. The desktop window's is its
  // own host, `local`; a browser page names it with `/device/<id>/` (or a
  // legacy `?device=`). Without one, the page serves Cloud Chat.
  let page_device = if desktop {
    Some(@interop.LocalDeviceId)
  } else if local_console {
    Some("host")
  } else if navigation_device_from_location() is Some(device) {
    Some(device)
  } else {
    @interop.page_query_param("device")
  }
  // Capture the browser's exact local path once before the first render.
  // Preserve the complete navigation target across OAuth;
  // reading `window.location` later from `view` would make rendering impure.
  let (login_return_to, show_icp_filing) = if @interop.js_prop(
      @js.globalThis, "location",
    )
    is Some(location) {
    let pathname : String? = @js.Cast::into(
      (location.get_with_string("pathname") : @js.Value),
    )
    let search : String? = @js.Cast::into(
      (location.get_with_string("search") : @js.Value),
    )
    let hostname : String? = @js.Cast::into(
      (location.get_with_string("hostname") : @js.Value),
    )
    let return_to = if pathname is Some(pathname) &&
      pathname.has_prefix("/") &&
      !pathname.has_prefix("//") {
      pathname + search.unwrap_or("")
    } else {
      "/console/"
    }
    (
      return_to,
      is_icp_filing_host(desktop~, android~, native_sidebar~, hostname),
    )
  } else {
    ("/console/", false)
  }
  let language : @i18n.Preference = if !desktop && domestic_site {
    SimplifiedChinese
  } else {
    System
  }
  {
    // The desktop window owns its host outright, so its one channel is in
    // place from the start; a browser page starts empty and fills `devices`
    // from the fetched roster (`apply_roster`).
    pending_previews: Map([]),
    cloud: @cloud.State::empty(),
    chat_navigation_generation: 0,
    devices: if desktop {
      [
        Device::active(
          empty_device_state(@interop.ChannelId::Local),
          name="MoonBit 365",
        ),
      ]
    } else {
      []
    },
    ssh_ui: SshUi::empty(),
    websocket_epoch: 0,
    focused: @interop.ChannelId::Local,
    default_model: Deepseek(V4Flash),
    default_prompt: @prompt.Model::new(),
    default_agent: OpenSeekAgent,
    conversation_approval_modes: [],
    pinned_conversations: [],
    openseek_reasoning: ThinkingHigh,
    glm_reasoning: ThinkingOff,
    openai_oauth_reasoning: None,
    max_steps: DefaultMaxSteps,
    cloud_followup_behavior: FollowupSteer,
    api_connection_probe: None,
    api_balance: ApiBalanceState::empty(),
    setup_api_key: "",
    setup_api_key_generation: 0,
    openai_oauth_callback_input: "",
    custom_model: None,
    is_apple,
    is_desktop: desktop,
    domestic_site,
    is_android_app: android,
    mobile: mobile || android,
    native_sidebar,
    window_focused: !desktop || @interop.page_has_focus(),
    page_hidden: !desktop && document_hidden(),
    app_version: "development",
    cloud_client_id: page_cloud_client_id,
    console_url: None,
    // Every page is the console. A browser page signs in against the relay
    // and verifies its selected device, if any, before that channel opens;
    // the desktop window starts where that ends, signed in to its own host
    // with its one device already listed.
    console: if desktop {
      local_console_state(login_return_to~)
    } else {
      empty_console_state(page_device, login_return_to~)
    },
    system_dark: host_prefers_dark(desktop),
    display: {
      theme: System,
      language,
      app_font_size: None,
      minimal_transcript: true,
      notification_corner: BottomRight,
      tree_layout: RightSidebar,
      work_sidebar_layout: BrowseByProject,
    },
    locale: language.resolve([]),
    fps_overlay_enabled: false,
    narrow,
    // An iPhone keeps its native drawer when rotation exposes a wide viewport.
    sidebar: {
      desktop_open: !native_sidebar,
      drawer_open: false,
      pending_reveal: None,
    },
    right_panel_open: false,
    right_panel_menu_open: false,
    dock_tab_menu_open: false,
    right_panel_expanded: false,
    jobs: @jobs.State::empty(),
    changes: @session_changes.State::initial(),
    excerpt_revisions: Map([]),
    cloud_excerpt_sync: Map([]),
    overview_open: false,
    folded_projects: [],
    moonbit365_privacy_notice: Pending,
    show_icp_filing,
    overview: @conversation_overview.State::initial(),
    github: @github.State::empty(),
    terminal_panel: @terminal.PanelState::closed(),
    terminal_panel_op_seq: 0,
    active_session: "",
    loading_conversation: None,
    transcript_request_generation: 0,
    page_namespace: generated_session_id(),
    submission_sequence: 0,
    transcript_scroll: @sorted_map.SortedMap::empty(),
    conversations: [],
    project_picker: None,
    pending_project_adoption: None,
    archive_confirm: None,
    delete_confirm: Empty,
    delete_pending: None,
    deletes_in_flight: [],
    conversation_rename: None,
    conversation_fork: None,
    fork_focus: None,
    selected_conversation: None,
    conversation_load_failure: None,
    screen: Chat,
    settings_open: false,
    settings_overview: false,
    adding_device: false,
    settings_section: General,
    archived_chats_query: "",
    skills_dialog_open: false,
    schedules_dialog_open: false,
    keyboard_shortcuts_open: false,
    artifact_followup: None,
    navigation: AppNavigation::empty(),
    navigation_initial: if desktop {
      None
    } else {
      Some(navigation_initial_path(login_return_to, page_device))
    },
    schedules: SchedulePage::empty(),
    connectors: @connectors.State::empty(),
    cloud_connectors: @connectors.State::empty(),
    skills: @skills.State::empty(),
    installed_skills: [],
    cloud_skills: [],
    composer_context_generation: 0,
    select_menu: None,
    composer_entry_changes: [],
    quick_open: None,
    quick_open_seq: 0,
    git_request_generation: 0,
    git_details_open: false,
    docks: Map([]),
    file_panel: @fileeditor.State::empty(),
    pending_review_context: None,
    preview: @preview.State::empty(),
    browser_chrome: @browser_chrome.State(),
    notifications: [],
    notification_seq: 0,
    self_update: @self_update.State(),
    api_setup: Armed,
    session_search: @session_search.Model(),
    session_search_hosts: HostSessionSearchState::empty(),
    github_import: None,
    cloud_project_editor: None,
    cloud_new_session_pending: false,
    session_import_dialog: @session_import.Model(),
    cloud_subagents: None,
    cloud_subagents_generation: 0,
    export_dialog: @export_dialog.Model(),
    file_share_dialog: @export_dialog.Model(id_prefix="file-share"),
    downloads: @downloads.Model(),
    workspace_settings_dialog: None,
    account: None,
    is_guest: false,
    account_epoch: 0,
    account_controls: AccountControls::initial(),
    remote_access: None,
    account_checked: false,
    remote_access_error: None,
  }
}

///|
fn Model::sidebar_open(self : Model) -> Bool {
  if self.narrow {
    self.sidebar.drawer_open
  } else {
    self.sidebar.desktop_open
  }
}

///|
/// Whether the shortcuts cheat sheet may open over the current surface.
/// Settings stays eligible because the dialog opens above it and returns
/// cleanly on close; blocking confirmation/picker/connection-lost surfaces
/// keep exclusive ownership of keyboard input.
fn Model::can_open_keyboard_shortcuts(self : Model) -> Bool {
  !(self.is_desktop && self.bridge_state() is BridgeLost(_)) &&
  self.project_picker is None &&
  self.cloud_project_editor is None &&
  self.workspace_settings_dialog is None &&
  self.archive_confirm is None &&
  !(self.delete_confirm is Open(_)) &&
  !self.api_setup.is_open() &&
  !self.self_update.confirming_restart()
}

///|
fn Model::with_sidebar_open(self : Model, open : Bool) -> Model {
  let sidebar = if self.narrow {
    { ..self.sidebar, drawer_open: open, }
  } else {
    { ..self.sidebar, desktop_open: open, }
  }
  { ..self, sidebar, }
}

///|
fn Model::with_drawer_closed(self : Model) -> Model {
  if self.sidebar.drawer_open {
    { ..self, sidebar: { ..self.sidebar, drawer_open: false, }, }
  } else {
    self
  }
}

///|
fn Model::toggle_select_menu(self : Model, menu : SelectMenu) -> Model {
  if menu is (TrayEnvironmentMenu(..) | TrayProjectMenu(..) | TrayBranchMenu) &&
    !self.session_tray_editable() {
    return self
  }
  let select_menu = if self.select_menu is Some(open_menu) &&
    open_menu.same_menu(menu) {
    None
  } else {
    Some(menu)
  }
  { ..self, select_menu, git_details_open: false, }
}

///|
/// Local host access and Cloud sign-in are independent on this page.
fn Model::is_local_console(self : Model) -> Bool {
  !self.is_desktop && self.console.page_device == Some("host")
}

///|
/// The browser console served by a relay, as opposed to the desktop window
/// or the Local Console.
fn Model::is_relay_console(self : Model) -> Bool {
  !self.is_desktop && self.console.page_device != Some("host")
}

///|
fn Model::show_app_downloads(self : Model) -> Bool {
  self.is_relay_console() && !self.is_android_app && !self.is_domestic_web()
}

///|
/// The hosted domestic browser deployment (`https://moonbit365.cn`).
fn Model::is_domestic_web(self : Model) -> Bool {
  !self.is_desktop && self.domestic_site
}

///|
fn Model::device(self : Model, channel : @interop.ChannelId) -> Device? {
  self.devices.iter().find_first(device => device.channel == channel)
}

///|
fn Model::device_by_id(self : Model, id : String) -> Device? {
  self.device(@interop.ChannelId::of_device(id))
}

///|
fn Model::has_active_devices(self : Model) -> Bool {
  self.devices.any(device => device.state is Some(_))
}

///|
/// The state of one connected channel; `None` for a channel this page does
/// not hold — including an offline relay device that has never connected, a
/// browser page's query-selected device before the roster verifies and
/// connects it, or a retired target.
fn Model::device_state(
  self : Model,
  channel : @interop.ChannelId,
) -> DeviceState? {
  self.device(channel).bind(device => device.state)
}

///|
/// Whether this page owns host features, including while its selected device
/// is offline. A browser Cloud page has no device; Desktop always owns its host.
fn Model::has_host(self : Model) -> Bool {
  self.is_desktop || self.console.page_device is Some(_)
}

///|
/// Whether the Work list has a device to show. A browser Cloud page holds its
/// account's online devices before it works on any of them.
fn Model::work_available(self : Model) -> Bool {
  self.has_host() || self.has_active_devices()
}

///|
/// Resolve the channel selected in `focused` to its connected device state.
/// This is application navigation state, not DOM or window focus. `None`
/// means the selected channel is not currently active in `devices`.
fn Model::focused_device(self : Model) -> DeviceState? {
  self.device_state(self.focused)
}

///|
/// Replace the active state sharing `dev`'s channel, copy-on-write — prior
/// model snapshots keep their own devices array. An absent or offline device
/// is not adopted: device state only ever exists for channels the page
/// activated.
fn Model::replace_device(self : Model, dev : DeviceState) -> Model {
  let devices = self.devices.copy()
  for index, existing in devices {
    if existing.channel == dev.channel && existing.state is Some(_) {
      devices[index] = { ..existing, state: Some(dev), }
      return { ..self, devices, }
    }
  }
  { ..self, devices, }
}

///|
/// The focused channel's connection generation — the fence root-scoped
/// fetches (host settings, session snapshots) stamp on their requests. 0
/// when the page holds no devices; no reply ever arrives to check it there.
fn Model::focused_connection_generation(self : Model) -> Int32 {
  match self.focused_device() {
    Some(dev) => dev.connection_generation
    None => 0
  }
}

///|
/// Move the focused channel's "New chat" placement.
fn Model::with_active_store(self : Model, store : @common.Uri?) -> Model {
  guard self.focused_device() is Some(dev) else { return self }
  self.replace_device({ ..dev, active_store: store, })
}

///|
fn DeviceState::workspace(self : DeviceState, uri : @common.Uri) -> Workspace? {
  self.workspaces.iter().find_first(ws => ws.uri == uri)
}

///|
fn DeviceState::is_independent_store(
  self : DeviceState,
  uri : @common.Uri,
) -> Bool {
  self.conversation_workspace == Some(uri)
}

///|
fn DeviceState::has_session_store(
  self : DeviceState,
  uri : @common.Uri,
) -> Bool {
  self.is_independent_store(uri) || self.has_workspace(uri)
}

///|
fn DeviceState::has_workspace(self : DeviceState, uri : @common.Uri) -> Bool {
  self.workspaces.any(ws => ws.uri == uri)
}

///|
fn DeviceState::workspace_uris(self : DeviceState) -> Array[@common.Uri] {
  self.workspaces.map(ws => ws.uri)
}

///|
fn DeviceState::map_workspace(
  self : DeviceState,
  uri : @common.Uri,
  f : (Workspace) -> Workspace,
) -> DeviceState {
  guard self.has_workspace(uri) else { return self }
  {
    ..self,
    workspaces: self.workspaces.map(ws => if ws.uri == uri { f(ws) } else { ws }),
  }
}

///|
fn DeviceState::with_workspaces(
  self : DeviceState,
  uris : Array[@common.Uri],
) -> DeviceState {
  let workspaces = uris.map(uri => {
    match self.workspace(uri) {
      Some(ws) => ws
      None => Workspace(uri)
    }
  })
  { ..self, workspaces, }
}

///|
/// Keep the selected conversation group or project. A fresh connection
/// still opens the first registered project when one is available.
fn DeviceState::target_store(self : DeviceState) -> @common.Uri? {
  match self.active_store {
    Some(project) => Some(project)
    None => self.workspaces.get(0).map(ws => ws.uri)
  }
}

///|
/// A draft route can reuse the host's independent group or any project
/// still registered on the selected device.
fn DeviceState::draft_store(self : DeviceState) -> @common.Uri? {
  if self.active_store is Some(project) &&
    self.has_session_store(project) &&
    !self.is_chat_workspace(project) {
    return Some(project)
  }
  self.workspaces
  .iter()
  .find_first(ws => !self.is_chat_workspace(ws.uri))
  .map(ws => ws.uri)
}

///|
/// The focused device's display name — the console banner's subject.
fn Model::focused_device_name(self : Model) -> String {
  self.device(self.focused).map_or("MoonBit 365", device => device.name)
}

///|
/// The focused channel's bridge state, `Connecting` when the page holds no
/// devices — keeps the view total before a browser console's roster lands.
fn Model::bridge_state(self : Model) -> BridgeState {
  match self.focused_device() {
    Some(dev) => dev.bridge
    None => Connecting
  }
}

///|
/// The signed-in account's Cloud access, as Cloud requests carry it.
fn Model::cloud_skills_access(self : Model) -> @cloud_client.Access? {
  self.account.map(account => { token: account.token, epoch: self.cloud.epoch, })
}

///|
/// The management page's target is independent of conversation navigation.
/// Navigation supplies only its initial choice. Removed devices and previous
/// accounts are excluded by the current list of authorized libraries.
fn Model::skills_input(self : Model) -> @skills.Input {
  let choices = self.skills_library_choices()
  if self.skills.selection() is Some(selected) &&
    choices.any(choice => choice.value == selected.library) {
    return {
      library: selected.library,
      installed: selected.installed,
      choices,
      locale: self.locale,
    }
  }
  let library = if self.cloud_skills_access() is Some(access) &&
    (!self.has_host() || self.selected_conversation is Some(CloudSelection(..))) {
    @skills.Cloud(access)
  } else {
    @skills.Host(self.focused)
  }
  let library = if choices.any(choice => choice.value == library) {
    library
  } else {
    choices.get(0).map(choice => choice.value).unwrap_or(library)
  }
  {
    library,
    installed: match library {
      Cloud(_) => self.cloud_skills
      Host(channel) if channel == self.focused => self.installed_skills
      Host(_) => []
    },
    choices,
    locale: self.locale,
  }
}

///|
/// The focused host's settings, once this connection has accepted an
/// authoritative status.
fn Model::host_settings(self : Model) -> HostSettings? {
  self.focused_device().bind(dev => dev.host_settings.current)
}

///|
/// Whether the focused host has supplied an authoritative settings snapshot
/// for the current bridge connection.
fn Model::host_settings_loaded(self : Model) -> Bool {
  self.host_settings() is Some(_)
}

///|
/// The focused host's provider. Until it reports, this is the host store's
/// zero-config provider; the controls that edit it stay disabled meanwhile.
fn Model::api_provider(self : Model) -> ApiProvider {
  self.host_settings().map_or(Deepseek, settings => settings.endpoint.provider)
}

///|
/// The focused host's follow-up behavior, defaulting like `api_provider`;
/// device-less Cloud uses its browser preference.
fn Model::followup_behavior(self : Model) -> FollowupBehavior {
  if self.has_host() {
    self
    .host_settings()
    .map_or(FollowupSteer, settings => settings.endpoint.followup_behavior)
  } else {
    self.cloud_followup_behavior
  }
}

///|
/// Rewrite one device's mirror. A channel this page does not hold has none.
fn Model::map_host_settings(
  self : Model,
  channel : @interop.ChannelId,
  f : (HostSettingsMirror) -> HostSettingsMirror,
) -> Model {
  guard self.device_state(channel) is Some(dev) else { return self }
  self.replace_device({ ..dev, host_settings: f(dev.host_settings), })
}

///|
fn Model::with_setup_api_key(self : Model, value : String) -> Model {
  {
    ..self,
    setup_api_key: value,
    setup_api_key_generation: self.setup_api_key_generation + 1,
  }
}

///|
fn Model::clear_credential_drafts(self : Model) -> Model {
  { ..self.with_setup_api_key(""), openai_oauth_callback_input: "", }
}

///|
/// Drop the focused host's form state before the UI acts on another host
/// or connection: the staged key and any unsaved prompt text were typed for
/// the old one, and the setup modal closes with the snapshot it was
/// rendering. The next authoritative snapshot reopens it if still warranted.
fn Model::reset_api_setup(self : Model) -> Model {
  {
    ..self.clear_credential_drafts(),
    api_setup: self.api_setup.close(),
    api_balance: self.api_balance.forget(),
    default_prompt: @prompt.Model::new(),
  }
}

///|
/// Load the focused host's committed prompt default into the Settings
/// editor, keeping any unsaved text that still differs from it.
fn Model::receive_default_prompt(self : Model) -> Model {
  guard self.host_settings() is Some(settings) else { return self }
  {
    ..self,
    default_prompt: self.default_prompt.receive(
      settings.prompt_source,
      settings.custom_prompt,
    ),
  }
}

///|
/// Why the focused host's last settings read failed, until a status lands.
fn Model::host_settings_error(self : Model) -> String? {
  self.focused_device().bind(dev => dev.host_settings.error)
}

///|
fn Model::reopen_closing_setup(self : Model) -> Model {
  if self.api_setup is Closing {
    { ..self, api_setup: Open, }
  } else {
    self
  }
}

///|
/// Whether the focused host has settings writes in flight.
fn Model::host_settings_saving(self : Model) -> Bool {
  self.focused_device() is Some(dev) && !dev.host_settings.pending.is_empty()
}

///|
/// Fold one authoritative status into `channel`'s mirror. Whether the result
/// is usable — and how loudly to say so when it is not — is the update
/// handlers' call (the API-setup modal, the Settings guide); this fold only
/// mirrors the store, so a payload applied from a deferred flush can never
/// yank the screen around on its own.
fn Model::apply_host_settings(
  self : Model,
  channel : @interop.ChannelId,
  settings : HostSettings,
) -> Model {
  let previous_endpoint = self
    .device_state(channel)
    .bind(dev => dev.host_settings.current)
    .map(current => current.endpoint)
  let next = self.map_host_settings(channel, mirror => mirror.apply(settings))
  let endpoint_changed = channel == next.focused &&
    (match previous_endpoint {
      None => true
      Some(previous) =>
        previous.provider != settings.endpoint.provider ||
        (
          settings.endpoint.provider is Custom &&
          previous.config(Custom).api_url !=
          settings.endpoint.config(Custom).api_url
        )
    })
  // Drop an orphaned custom-model edit draft if its target entry disappeared
  // or the host switched away from Custom.
  let custom_model = if channel == next.focused {
    match next.custom_model {
      Some(_) if !(settings.endpoint.provider is Custom) => None
      Some({ original: Some(original), .. }) if !settings.models.any(entry => {
          entry.id == original
        }) => None
      other => other
    }
  } else {
    next.custom_model
  }
  let next = if endpoint_changed {
    { ..next.with_setup_api_key(""), custom_model, }
  } else {
    { ..next, custom_model, }
  }
  let next = if channel == next.focused {
    next.receive_default_prompt()
  } else {
    next
  }
  let next = next.align_new_chats_with_provider(channel)
  // A draft opened before this host's first snapshot captures its prompt
  // now; one that already captured a prompt keeps it.
  {
    ..next,
    conversations: next.conversations.map(conv => {
      if conv.device == channel &&
        conv.system_prompt is None &&
        conv.durable_frontier() == 0 &&
        !conv.is_running() {
        {
          ..conv,
          system_prompt: Some(settings.prompt_text(conv.engine_model)),
        }
      } else {
        conv
      }
    }),
  }
}

///|
/// The base prompt a new draft on `channel` captures, once that host's
/// settings have arrived; until then the draft cannot be sent.
fn Model::draft_system_prompt(
  self : Model,
  channel : @interop.ChannelId,
  model : @deepseek.Model,
) -> String? {
  self
  .device_state(channel)
  .bind(dev => dev.host_settings.current)
  .map(settings => settings.prompt_text(model))
}

///|
fn Conversation::prompt_ready(self : Conversation) -> Bool {
  self.system_prompt is Some(_) ||
  self.durable_frontier() > 0 ||
  self.is_running()
}

///|
/// Keep `channel`'s never-started chats aligned with that host's endpoint,
/// and the default model with it while it is focused. Stored and
/// already-running conversations remain pinned: changing their model behind
/// the user's back would rewrite conversation semantics, while a fresh chat
/// has no history to preserve and otherwise begins with a known-bad
/// provider/model mismatch. A retained draft on a background host is
/// included: its cached settings arm Send as soon as it is reopened.
fn Model::align_new_chats_with_provider(
  self : Model,
  channel : @interop.ChannelId,
) -> Model {
  guard self.device_state(channel) is Some(dev) &&
    dev.host_settings.current
    is Some({ endpoint: { provider, .. }, models, .. }) else {
    return self
  }
  if provider is OpenAIOAuth &&
    (!dev.openai_oauth.loaded || dev.openai_oauth.models.is_empty()) {
    return self
  }
  let model_aligned = (model : @deepseek.Model) => {
    match provider {
      // On a custom endpoint, only models configured in its saved entries are
      // served; removed or unconfigured ones fall forward to a saved entry.
      Custom => find_custom_model(models, model) is Some(_)
      OpenAIOAuth =>
        find_openai_oauth_model(dev.openai_oauth.models, model) is Some(_)
      _ => model.matches_provider(provider)
    }
  }
  let fallback = provider_default_model_for(
    provider,
    models,
    openai_models=dev.openai_oauth.models,
  )
  let next = if channel == self.focused && !model_aligned(self.default_model) {
    { ..self, default_model: fallback, }
  } else {
    self
  }
  let new_chat_model = if model_aligned(next.default_model) {
    next.default_model
  } else {
    fallback
  }
  let conversations = next.conversations.map(conv => {
    if conv.device == channel &&
      !model_aligned(conv.engine_model) &&
      next.conversation_is_new_chat(conv) {
      { ..conv, engine_model: new_chat_model, }
    } else {
      conv
    }
  })
  { ..next, conversations, }
}

///|
/// The reasoning `conv`'s next operation runs with: its own when it has one,
/// otherwise the page's preference for its model's family.
fn Model::conversation_reasoning(
  self : Model,
  conv : Conversation,
) -> @protocol.Thinking {
  conv.reasoning.unwrap_or_else(() => self.reasoning_for(conv.engine_model))
}

///|
/// The reasoning preference for one model family. GLM's `ThinkingOff` wire
/// value is translated by the engine to its lowest supported effort (`low`).
fn Model::reasoning_for(
  self : Model,
  engine_model : @deepseek.Model,
) -> @protocol.Thinking {
  match engine_model {
    Glm(_) => self.glm_reasoning
    Deepseek(_) | Kimi(_) | Custom(_, ..) => self.openseek_reasoning
  }
}

///|
fn Model::provider_for(
  self : Model,
  channel : @interop.ChannelId,
) -> ApiProvider {
  self
  .device_state(channel)
  .bind(dev => dev.host_settings.current)
  .map_or(Deepseek, settings => settings.endpoint.provider)
}

///|
fn Model::openai_oauth_model_for(
  self : Model,
  channel : @interop.ChannelId,
  engine_model : @deepseek.Model,
) -> @protocol.OpenAIOAuthModelInfo? {
  guard self.provider_for(channel) is OpenAIOAuth else { return None }
  let models = match self.device_state(channel) {
    Some(dev) => dev.openai_oauth.models
    None => []
  }
  find_openai_oauth_model(models, engine_model)
}

///|
/// Resolve the active OpenAI OAuth reasoning effort for `conv` from the live
/// model's `supported_reasoning_levels`, preferring the conversation's pinned
/// choice, then the saved OpenAI OAuth preference, then the model's advertised
/// `default_reasoning_level`, then the first supported level.
fn Model::conversation_openai_reasoning(
  self : Model,
  conv : Conversation,
) -> String? {
  guard self.openai_oauth_model_for(conv.device, conv.engine_model)
    is Some(entry) else {
    return None
  }
  let supported = entry.supported_reasoning_levels
  if supported.is_empty() {
    return None
  }
  if conv.reasoning_effort is Some(effort) && supported.contains(effort) {
    return Some(effort)
  }
  if self.openai_oauth_reasoning is Some(effort) && supported.contains(effort) {
    return Some(effort)
  }
  if entry.default_reasoning_level is Some(def) &&
    !def.is_blank() &&
    supported.contains(def) {
    return Some(def)
  }
  Some(supported[0])
}

///|
/// Apply `channel`'s newest deferred status once its optimistic writes no
/// longer protect the form. For the focused host the settled mirror then
/// decides the setup modal like any other snapshot — a deferred first
/// snapshot (an optimistic write races it here) must be able to open the
/// modal, not just retire it.
fn Model::flush_host_settings(
  self : Model,
  channel : @interop.ChannelId,
) -> Model {
  guard self.device_state(channel) is Some(dev) else { return self }
  let mirror = dev.host_settings
  let next = if mirror.deferred is Some(settings) && mirror.accepts(settings) {
    self.apply_host_settings(channel, settings)
  } else {
    self.map_host_settings(channel, mirror => { ..mirror, deferred: None, })
  }
  if channel == next.focused {
    next.settle_api_setup()
  } else {
    next
  }
}

///|
/// Whether the composer should carry the BYOK reminder — the durable surface
/// once the setup modal was dismissed, because a greyed Send with no
/// explanation anywhere in the UI is the state the modal exists to prevent.
/// Gated on the loaded mirror so a reconnect's loading mirror cannot flash
/// it, and shown regardless of the dismissal: quiet must not mean lost.
fn Model::api_setup_banner_visible(self : Model) -> Bool {
  self.bridge_state() is Connected &&
  self.host_settings_loaded() &&
  !self.api_ready()
}

///|
fn is_icp_filing_host(
  desktop~ : Bool,
  android~ : Bool = false,
  native_sidebar~ : Bool = false,
  hostname : String?,
) -> Bool {
  !desktop && !android && !native_sidebar && hostname == Some("moonbit365.cn")
}

///|
fn Model::cloud_icp_filing_visible(self : Model) -> Bool {
  self.show_icp_filing && self.cloud_selected()
}

///|
/// Whether the Work composer should show the one-time privacy notice for the
/// MoonBit 365 provider: only once the host is ready to send through MoonBit
/// 365 and the user has not dismissed the notice on this profile.
fn Model::moonbit365_privacy_notice_visible(self : Model) -> Bool {
  self.bridge_state() is Connected &&
  self.api_provider() is MoonBit365 &&
  self.api_ready() &&
  self.moonbit365_privacy_notice is Shown
}

///|
/// The one rule for the API-setup modal, applied whenever the settings
/// mirror settles: a usable endpoint retires the modal and re-arms the
/// announcement for the next break; an explicit "Not now" holds until then;
/// Settings and Cloud stay modal-free; otherwise an unusable endpoint keeps
/// the modal up — the key is
/// the one thing SeekMoon cannot run without, so a dismissible toast is not
/// loud enough.
fn Model::settle_api_setup(self : Model) -> Model {
  // A loading mirror's neutral values are not a verdict on the endpoint;
  // a flush with nothing applied (a failed save before any snapshot) must
  // not announce them.
  guard self.host_settings_loaded() else { return self }
  if self.api_ready() {
    // Custom setup spans URL, optional API key, and custom models, so once
    // the modal is open on Custom it stays open until the user explicitly
    // finishes (`Closing` retires once its final save settles) or switches to
    // another ready provider/surface.
    if self.api_setup is Open &&
      self.api_provider() is Custom &&
      !self.settings_dialog_open() &&
      !self.cloud_selected() {
      self
    } else {
      { ..self, api_setup: Armed, }
    }
  } else if self.api_setup is Dismissed ||
    self.settings_dialog_open() ||
    self.cloud_selected() {
    { ..self, api_setup: self.api_setup.close(), }
  } else {
    { ..self, api_setup: Open, }
  }
}

///|
/// Whether the configured endpoint is usable as it stands: keyed providers
/// need their own credential, OpenAI OAuth additionally needs at least one
/// live model once OAuth status has loaded, and a custom endpoint needs a
/// plausible URL. OpenRouter uses the same model selector as the official
/// DeepSeek endpoint. The credentials themselves live on the host; a start
/// carries none.
fn Model::api_ready(self : Model) -> Bool {
  guard self.host_settings() is Some(settings) else { return false }
  match settings.endpoint.provider {
    OpenAIOAuth => {
      let oauth = self.openai_oauth()
      settings.endpoint.ready() &&
      (
        (!oauth.loaded && !oauth.status_unavailable()) ||
        (oauth.signed_in && !oauth.models.is_empty())
      )
    }
    _ => settings.endpoint.ready()
  }
}

///|
fn Model::openai_oauth(self : Model) -> OpenAIOAuthState {
  self
  .focused_device()
  .map_or(OpenAIOAuthState::empty(), dev => dev.openai_oauth)
}

///|
fn HostEndpoint::ready(self : HostEndpoint) -> Bool {
  match self.provider {
    Deepseek | MoonBit365 | OpenAIOAuth | Glm | OpenRouter => self.key_saved()
    Custom => plausible_endpoint_url(self.config(Custom).api_url.unwrap_or(""))
  }
}

///|
/// Whether a custom endpoint URL is complete enough to try: an http(s)
/// scheme followed by at least one host character. The URL is pushed to the
/// host per keystroke, so a prefix the user is still typing must not read
/// as usable — that would retire the setup modal mid-word and arm Send
/// against an endpoint every run fails on.
fn plausible_endpoint_url(url : String) -> Bool {
  url.trim() =~ re"^https?://[^/]"
}

///|
/// The status implied by the settings alone: whether the configured endpoint
/// is ready to accept a prompt, and what is missing when it is not.
fn Model::settings_status(self : Model) -> Status {
  if self.api_ready() {
    Ready
  } else if self.api_provider() is (Deepseek | Glm | OpenRouter) {
    ApiKeyRequired
  } else {
    SetupRequired
  }
}

///|
/// The status the top bar shows: bridge problems first, then the active
/// conversation's own run state, and — only when that conversation is idle —
/// the settings-derived readiness. Purely derived, so update handlers never
/// have to keep a stored status in sync with settings changes.
fn Model::display_status(self : Model) -> Status {
  // A remote outage has one persistent composer notice; keep the topbar
  // compact even after several retries instead of repeating a full error.
  if !self.is_desktop &&
    self.focused_device() is Some(device) &&
    device.reconnect_failures > 0 {
    return Reconnecting
  }
  match self.bridge_state() {
    Connecting => WaitingBridge
    BridgeLost(message) => Unavailable(message)
    HostIncompatible => {
      let message = match self.focused {
        Remote(id) => self.ssh_ui.host_errors.get(id)
        Local => None
      }
      Unavailable(
        message.unwrap_or_else(() => {
          shell_text(self.locale, HostIncompatibleNotice)
        }),
      )
    }
    // Onboarding has no conversation and therefore no run of its own; the
    // settings-derived readiness is the whole of what can be reported.
    Connected =>
      match self.active_conversation().map(conv => conv.run) {
        None | Some(NoRun(ended=None)) => self.settings_status()
        Some(NoRun(ended=Some(RunFailed))) => Failed
        Some(NoRun(ended=Some(RunErrored))) => Errored
        Some(NoRun(ended=Some(RunFinished(outcome)))) => Finished(outcome)
        Some(Starting(..)) | Some(Open(stage=Opened, ..)) => Running
        Some(Open(stage=AtStep(step), ..)) => Step(step)
        Some(Open(stage=Cancelling, ..)) => Cancelling
      }
  }
}

///|
fn Model::find_conversation(
  self : Model,
  channel : @interop.ChannelId,
  session_id : String,
) -> Conversation? {
  self.conversations
  .iter()
  .find_first(conv => conv.device == channel && conv.session_id == session_id)
}

///|
/// Capture the exact lifecycle identity of every session currently known to
/// this page. Absence is meaningful too: a snapshot may introduce an unknown
/// session only if no live notification materialized it before the reply.
fn Model::run_snapshot_frontier(
  self : Model,
  channel : @interop.ChannelId,
) -> Array[RunSnapshotFrontier] {
  [
    for conv in self.conversations if conv.device == channel => {
      let state = match conv.run {
        NoRun(..) => SnapshotIdle(last_run_id=conv.last_run_id)
        Starting(submission_id~) => SnapshotStarting(submission_id~)
        Open(run_id~, ..) => SnapshotOpen(run_id~)
      }
      let initial_ids = [
        ..if conv.pending_prompt is Some(pending) {
          [pending.submission_id]
        },
      ]
      { session: conv.session_id, state, initial_ids, }
    }
  ]
}

///|
/// Whether `session` still has exactly the lifecycle state captured when a
/// runs snapshot began. This is the acceptance gate for each positive row.
/// If the session was absent from the frontier, it must still be absent now.
fn Model::matches_run_snapshot_frontier(
  self : Model,
  channel : @interop.ChannelId,
  frontier : Array[RunSnapshotFrontier],
  session : String,
) -> Bool {
  for captured in frontier {
    if captured.session == session {
      guard self.find_conversation(channel, session) is Some(conv) else {
        return false
      }
      return match captured.state {
        SnapshotIdle(last_run_id~) =>
          conv.run is NoRun(..) && conv.last_run_id == last_run_id
        SnapshotStarting(submission_id~) =>
          conv.run is Starting(submission_id=current) &&
          current == submission_id
        SnapshotOpen(run_id~) =>
          conv.run is Open(run_id=current, ..) && current == run_id
      }
    }
  }
  self.find_conversation(channel, session) is None
}

///|
/// Match a replayed completion to the exact lifecycle owner captured when
/// `agent.runs` began. Starting has no run id yet, so it uses the client's
/// submission id; Open/Idle use the host run id. The session is required in
/// every case, and current state must still equal the captured cut.
fn Model::matched_settlement_frontier(
  self : Model,
  channel : @interop.ChannelId,
  frontier : Array[RunSnapshotFrontier],
  settlement : RecoveredSettlement,
) -> SettlementFrontierMatch? {
  guard self.find_conversation(channel, settlement.session) is Some(conv) else {
    return None
  }
  for captured in frontier {
    if captured.session == settlement.session {
      return match captured.state {
        SnapshotStarting(submission_id~) if conv.run
          is Starting(submission_id=current) &&
          current == submission_id &&
          settlement.submission_id is Some(recovered) &&
          recovered == submission_id =>
          Some(SettlementBySubmission(submission_id))
        SnapshotOpen(run_id~) if conv.run is Open(run_id=current, ..) &&
          current == run_id &&
          settlement.run_id == run_id => Some(SettlementByRun)
        SnapshotIdle(last_run_id=Some(run_id)) if conv.run is NoRun(..) &&
          conv.last_run_id is Some(current) &&
          current == run_id &&
          settlement.run_id == run_id => Some(SettlementByRun)
        _ =>
          if conv.run is NoRun(..) &&
            settlement.submission_id is Some(submission_id) &&
            captured.initial_ids.contains(submission_id) &&
            conv.has_initial_submission(submission_id) {
            Some(SettlementBySubmission(submission_id))
          } else {
            None
          }
      }
    }
  }
  None
}

///|
/// The session store on `channel`: the sidebar list's
/// grouping when the store knows the session, the live conversation's own
/// placement otherwise (a fresh chat that has not reached the store yet).
/// `None` when this page knows of neither — an id from a store it has not
/// listed, which nothing here can place.
fn Model::session_store(
  self : Model,
  channel : @interop.ChannelId,
  session_id : String,
) -> @common.Uri? {
  let sessions = match self.device_state(channel) {
    Some(dev) => dev.sessions
    None => []
  }
  for item in sessions {
    if item.id == session_id {
      return Some(item.workspace)
    }
  }
  match self.find_conversation(channel, session_id) {
    Some(conv) => Some(conv.store())
    // A sub-run's child (`<parent>-sr-N`) lives in its parent's store by
    // construction, and it is usually NOT listed while it runs: the inventory
    // is refreshed at connect, archive and unarchive, not when a child record
    // appears mid-run. A click on a workflow row must still open it, so it is
    // placed where its parent is; the host reads the record by id, and the
    // sub-run probe keeps it moving on screen.
    None =>
      match @transcript.subrun_parent(session_id) {
        Some(parent) => self.session_store(channel, parent)
        None => None
      }
  }
}

///|
/// The independent group's history sits beside its working directories.
/// Registered projects keep their history in their own .openseek folder.
fn DeviceState::store_for_session_root(
  self : DeviceState,
  session_root : @common.Uri?,
) -> @common.Uri? {
  guard session_root is Some(session_root) else { return None }
  if self.conversation_workspace is Some(group) &&
    @common.ext_uri.dirname(group) == session_root {
    return Some(group)
  }
  for ws in self.workspaces {
    if @resource.relative_to(session_root, ws.uri) ==
      Some(@pathx.Relative(".openseek")) {
      return Some(ws.uri)
    }
  }
  None
}

///|
/// Project broadcasts can arrive before the registry. Their .openseek
/// layout identifies the project. Other stores require a host-issued group.
fn DeviceState::placement_for_store_root(
  self : DeviceState,
  root : @common.Uri,
) -> @common.Uri? {
  if self.store_for_session_root(Some(root)) is Some(project) {
    return Some(project)
  }
  if @common.ext_uri.basename(root) == ".openseek" {
    return Some(@common.ext_uri.dirname(root))
  }
  None
}

///|
/// The newest archive disposition this connection observed for one exact
/// store-qualified record.
fn DeviceState::archive_override(
  self : DeviceState,
  key : ArchiveRecordKey,
) -> ArchiveDisposition? {
  self.archive_overrides
  .iter()
  .find_first(fact => fact.key == key)
  .map(fact => fact.disposition)
}

///|
/// One channel's archive disposition for `key` — the Model-level view
/// of `DeviceState::archive_override`.
fn Model::archive_override(
  self : Model,
  channel : @interop.ChannelId,
  key : ArchiveRecordKey,
) -> ArchiveDisposition? {
  guard self.device_state(channel) is Some(dev) else { return None }
  dev.archive_override(key)
}

///|
/// Record one archive notification as the sole current override for its
/// record on `channel`. This copy-on-write replacement is what lets every
/// later list or commit handler consult the same monotonic fact.
fn Model::with_archive_override(
  self : Model,
  channel : @interop.ChannelId,
  key : ArchiveRecordKey,
  disposition : ArchiveDisposition,
) -> Model {
  guard self.device_state(channel) is Some(dev) else { return self }
  // Leaving the live state — stored or deleted — makes the composer's cached
  // entry unaddressable, so the transition also records a retirement that
  // expires stale composer actions for this owner.
  let newly_retired = !(disposition is ArchiveLive) &&
    dev.archive_override(key) is (None | Some(ArchiveLive))
  let overrides = dev.archive_overrides.filter(item => item.key != key)
  overrides.push({ key, disposition, })
  let model = self.replace_device({ ..dev, archive_overrides: overrides, })
  if !newly_retired {
    return model
  }
  let composer_entry_changes = model.composer_entry_changes.copy()
  composer_entry_changes.push(
    @composer.Retire(@interop.Host({ channel, session: key.session, })),
  )
  { ..model, composer_entry_changes, }
}

///|
/// Whether re-reading this conversation can address a durable record. Local
/// a failed pre-persistence start does not prove one exists; using it as a
/// reload gate would turn every reconnect/reselect into three noisy
/// `session.load` failures for an unsaved chat.
fn Model::can_reload_transcript(self : Model, conv : Conversation) -> Bool {
  if conv.is_archived_read_only() ||
    conv.watermark > 0 ||
    !conv.messages.is_empty() ||
    conv.sync is ReloadFailed(..) ||
    // An outstanding command may already have been appended, and re-reading
    // is the only way to find out. Without this a `/goal` on an otherwise
    // empty conversation has nothing else to reload for, so the request
    // would wait for a snapshot that is never asked for.
    conv.awaits_durable_proof() {
    return true
  }
  match self.device_state(conv.device) {
    Some(dev) =>
      dev.sessions.any(item => {
        item.id == conv.session_id && item.workspace == conv.store()
      })
    None => false
  }
}

///|
/// The model a stored session last ran on, as its record (`model.json`)
/// reached this page through the sidebar listing.
priv struct RecordedModel {
  engine_model : @deepseek.Model
  reasoning : @protocol.Thinking
}

///|
/// What the record of `session` in `project`'s store recorded it runs on:
/// the live store's listing for a `LiveRecord`, the archived store's for an
/// `ArchivedRecord`. Both qualifiers matter because one id can be listed in
/// more than one store, and each record has its own `model.json`. `None` —
/// a session that recorded no model, one this page has not listed, or a
/// model name this build does not know — leaves the caller to pick its own
/// fallback: the page default usually, a live run's tier when the
/// conversation is first seen through one.
fn Model::recorded_model(
  self : Model,
  channel : @interop.ChannelId,
  session : String,
  project : @common.Uri,
  record : ConversationRecord,
) -> RecordedModel? {
  guard self.device_state(channel) is Some(dev) &&
    (match record {
      LiveRecord => dev.sessions
      ArchivedRecord => dev.archived
    })
    .iter()
    .find_first(item => item.id == session && item.workspace == project)
    is Some({ model_settings: Some(settings), .. }) &&
    parse_engine_model(settings.model) is Some(engine_model) else {
    return None
  }
  Some({ engine_model, reasoning: settings.thinking, })
}

///|
/// A fresh conversation for `record` of stored `session`, on the model that
/// record recorded or else the page default.
fn Model::stored_conversation(
  self : Model,
  channel : @interop.ChannelId,
  session : String,
  project : @common.Uri,
  record : ConversationRecord,
) -> Conversation {
  let recorded = self.recorded_model(channel, session, project, record)
  {
    ..empty_conversation(
      channel,
      session,
      project,
      model=recorded
        .map(recorded => recorded.engine_model)
        .unwrap_or(self.default_model),
      reasoning?=recorded.map(recorded => recorded.reasoning),
    ),
    checkout: self
    .device_state(channel)
    .map_or(project_checkout(project), dev => {
      dev.conversation_checkout(project, session)
    }),
    record,
  }
}

///|
/// Who answers this conversation's permission questions.
fn Model::approval_for(
  self : Model,
  channel : @interop.ChannelId,
  session : String,
) -> @protocol.OpenSeekApproval {
  let key = conversation_storage_key(channel, session)
  for (stored, mode) in self.conversation_approval_modes {
    if stored == key {
      return mode
    }
  }
  ApprovalReview
}

///|
/// Record who answers this conversation's permission questions.
fn Model::with_approval(
  self : Model,
  channel : @interop.ChannelId,
  session : String,
  approval : @protocol.OpenSeekApproval,
) -> Model {
  {
    ..self,
    conversation_approval_modes: approvals_with(
      self.conversation_approval_modes,
      conversation_storage_key(channel, session),
      approval,
    ),
  }
}

///|
/// Merge one choice into the persisted list and keep the most recent choices.
fn approvals_with(
  rows : Array[(String, @protocol.OpenSeekApproval)],
  key : String,
  approval : @protocol.OpenSeekApproval,
) -> Array[(String, @protocol.OpenSeekApproval)] {
  let merged = if approval is ApprovalReview { [] } else { [(key, approval)] }
  for row in rows {
    if row.0 != key && merged.length() < ConversationApprovalsLimit {
      merged.push(row)
    }
  }
  merged
}

///|
/// The conversation on screen, when there is one. `None` is the state the app
/// starts in and returns to whenever no project can hold a chat: the registry
/// has not arrived yet, or every project was detached. A conversation is
/// created only inside a project, so this is also the proof that the one on
/// screen has a workspace — the view forks here, and the onboarding branch is
/// the only place with no conversation to render.
fn Model::active_conversation(self : Model) -> Conversation? {
  guard !self.cloud_selected() else { return None }
  self.find_conversation(self.focused, self.active_session)
}

///|
/// The conversation the overview describes: the OpenSeek conversation on
/// screen, while the overview is shown.
fn Model::overview_conversation(self : Model) -> @interop.ConversationIdentity? {
  if self.overview_open &&
    self.screen is Chat &&
    self.cloud_identity() is Some(owner) {
    return Some(owner)
  }
  guard self.overview_open &&
    self.screen is Chat &&
    self.chat_column() is Transcript(conversation~, ..) else {
    return None
  }
  Some(
    Host({ channel: conversation.device, session: conversation.session_id, }),
  )
}

///|
/// The user's current conversation intent. During navigation this is the
/// explicitly selected row; otherwise the loaded conversation is the
/// selection. Keeping that fallback here prevents lifecycle code from having
/// to choose independently between `selected_conversation` and
/// `active_session`.
fn Model::conversation_selection(self : Model) -> ConversationSelection? {
  match self.host_selection() {
    Some(selected) => Some(selected)
    None =>
      self
      .active_conversation()
      .map(active => {
        channel: active.device,
        session: active.session_id,
        workspace: active.store(),
        record: if active.is_archived_read_only() {
          ArchivedRecord
        } else {
          LiveRecord
        },
      })
  }
}

///|
/// Resolve a component action against the conversation that currently owns
/// its local entry. An archive fact newer than the entry expires the action;
/// it must not reach either the archived record or a later reused id.
fn Model::conversation_for_composer_action(
  self : Model,
  identity : ComposerActionIdentity,
) -> Conversation? {
  guard self.accepts_composer_action(identity) &&
    identity.owner.host() is Some(owner) else {
    return None
  }
  self.find_conversation(owner.channel, owner.session)
}

///|
/// Whether the conversation on screen is a fresh "New chat" — nothing sent
/// yet and no stored record. While this holds, its project owns the sidebar
/// selection; the conversation itself appears there only after the first send.
fn Model::composing_new_chat(self : Model) -> Bool {
  guard self.active_conversation() is Some(conv) else { return false }
  self.conversation_is_new_chat(conv)
}

///|
/// Whether `conv` is a live conversation the store does not know yet.
fn Model::conversation_is_new_chat(self : Model, conv : Conversation) -> Bool {
  if conv.has_begun() || conv.is_archived_read_only() {
    return false
  }
  guard self.device_state(conv.device) is Some(dev) else { return true }
  !dev.sessions.any(item => {
    item.id == conv.session_id && item.workspace == conv.store()
  })
}

///|
/// The single unsent draft conversation for `workspace` on `channel`, if one
/// exists. Each workspace owns at most one draft; returning to that workspace's
/// compose entry or draft route reuses it until its first turn begins.
fn Model::workspace_draft(
  self : Model,
  channel : @interop.ChannelId,
  workspace : @common.Uri,
) -> Conversation? {
  self.conversations
  .rev_iter()
  .find_first(conv => {
    conv.device == channel &&
    conv.store() == workspace &&
    conv.sync is Synced &&
    self.loading_conversation != Some({ channel, session: conv.session_id, }) &&
    self.conversation_is_new_chat(conv)
  })
}

///|
/// Replace (or add) the entry sharing `conv`'s session id, copy-on-write —
/// prior model snapshots keep their own conversations array. A turn that
/// starts in the conversation on screen, from this client or another, locks
/// its approval mode, so the approval menu closes with it.
fn Model::replace_conversation(self : Model, conv : Conversation) -> Model {
  let select_menu = if self.select_menu is Some(OpenSeekApprovalMenu) &&
    conv.is_running() &&
    self.active_conversation() is Some(active) &&
    active.device == conv.device &&
    active.session_id == conv.session_id {
    None
  } else {
    self.select_menu
  }
  let conversations = self.conversations.copy()
  for index, existing in conversations {
    if existing.device == conv.device && existing.session_id == conv.session_id {
      conversations[index] = conv
      return { ..self, conversations, select_menu, }
    }
  }
  conversations.push(conv)
  { ..self, conversations, select_menu, }
}

///|
/// The conversation that owns run `run_id`. Engine events route by run id,
/// so a backgrounded conversation keeps receiving its own stream.
fn Model::conversation_by_run(
  self : Model,
  channel : @interop.ChannelId,
  run_id : String,
) -> Conversation? {
  self.conversations
  .iter()
  .find_first(conv => {
    conv.device == channel &&
    conv.run is Open(run_id=active, ..) &&
    active == run_id
  })
}

///|
/// The conversation that most recently owned run `run_id`, matched even after
/// the run finished. Used to route compaction events, which the engine stamps
/// with its last run id while sitting idle between turns.
fn Model::conversation_by_last_run(
  self : Model,
  channel : @interop.ChannelId,
  run_id : String,
) -> Conversation? {
  self.conversations
  .iter()
  .find_first(conv => {
    conv.device == channel && conv.last_run_id is Some(last) && last == run_id
  })
}

///|
/// The conversation holding an exact id-bearing steer receipt. A receipt may
/// trail its run's Finished event and even the next run's Started event, so
/// current/last run ownership alone is not enough to route it.
fn Model::conversation_by_pending_steer(
  self : Model,
  channel : @interop.ChannelId,
  submission_id : String,
  run_id : String,
) -> Conversation? {
  for conv in self.conversations.filter(conv => conv.device == channel) {
    for input in conv.pending_steers {
      if input.submission_id == submission_id &&
        input.run_id is Some(owner) &&
        owner == run_id {
        return Some(conv)
      }
    }
  }
  None
}

///|
/// Panel state survives page switches, but the panel is rendered only when
/// the current task supplies the identity and checkout needed by the host.
/// Rendering and read acknowledgment must agree on whether it covers a chat.
fn Model::file_panel_visible(self : Model) -> Bool {
  (!self.cloud_selected() || file_ctx(self).cloud_files is Some(_)) &&
  self.right_panel_open
}

///|
fn Model::transcript_is_visible(self : Model) -> Bool {
  self.window_focused &&
  !self.sidebar_tool_dialog_open() &&
  !(self.terminal_panel_visible() && self.terminal_panel.maximized) &&
  !(self.file_panel_visible() &&
  (
    self.right_panel_expanded ||
    self.narrow ||
    @mobile_shell.owns(WorkspacePanel)
  ))
}

///|
/// Whether this conversation is the transcript the reader can currently see.
/// Keeping this predicate separate from the unread bit makes window focus a
/// read-state input, not a second encoding of read state.
fn Model::conversation_is_visible(
  self : Model,
  channel : @interop.ChannelId,
  session_id : String,
) -> Bool {
  self.transcript_is_visible() &&
  self.screen is Chat &&
  !self.cloud_selected() &&
  channel == self.focused &&
  session_id == self.active_session
}

///|
/// Mark one conversation's completed turn as read. Badge synchronization is
/// derived from the resulting model transition by `update`.
fn Model::mark_conversation_read(
  self : Model,
  channel : @interop.ChannelId,
  session_id : String,
) -> Model {
  let conversations = self.conversations.map(conv => {
    if conv.device == channel && conv.session_id == session_id {
      { ..conv, unseen_finish: false, }
    } else {
      conv
    }
  })
  { ..self, conversations, }
}

///|
/// A foreground chat reads the currently selected conversation through its
/// latest completion. Other screens retain the unread state until the reader
/// returns to the transcript.
fn Model::mark_visible_conversation_read(self : Model) -> Model {
  guard self.transcript_is_visible() else { return self }
  if self.cloud_selected() {
    if self.cloud_identity() is Some(@interop.Cloud(account~, session~)) &&
      self.cloud.user_id == Some(account) {
      { ..self, cloud: self.cloud.mark_read(session), }
    } else {
      self
    }
  } else {
    self.mark_conversation_read(self.focused, self.active_session)
  }
}

///|
/// Make `session_id` the on-screen conversation, creating its entry in
/// `project` when it has none, and drop conversations with nothing worth
/// keeping. Exact input ownership is retained even after lifecycle recovery
/// closes a run: a late id-bearing receipt or rejection may still retract a
/// warning or restore its draft. Abandoned "New chat" husks die here instead
/// of accumulating.
///
/// `project` places only a conversation this page has never held. One that
/// already exists keeps the checkout location it was placed in, which may be a
/// worktree of that same project.
fn Model::activate(
  self : Model,
  channel : @interop.ChannelId,
  session_id : String,
  project : @common.Uri,
) -> Model {
  let conversations : Array[Conversation] = []
  let mut found = false
  for conv in self.conversations {
    if conv.device == channel && conv.session_id == session_id {
      found = true
      conversations.push(conv)
    } else if conv.worth_keeping() {
      conversations.push(conv)
    }
  }
  if !found {
    let conv = self.stored_conversation(
      channel,
      session_id,
      project,
      LiveRecord,
    )
    conversations.push({
      ..conv,
      system_prompt: self.draft_system_prompt(channel, conv.engine_model),
    })
  }
  // Activating a conversation is also what moves the UI's focus to its
  // device — a no-op while the app runs a single channel.
  let activated = {
    ..self,
    focused: channel,
    active_session: session_id,
    selected_conversation: conversations
    .iter()
    .find_first(conv => conv.device == channel && conv.session_id == session_id)
    .map(conv => {
      HostSelection({
        channel,
        session: session_id,
        workspace: conv.store(),
        record: if conv.is_archived_read_only() {
          ArchivedRecord
        } else {
          LiveRecord
        },
      })
    }),
    conversation_load_failure: None,
    conversations,
  }
  // `activate` is the explicit navigation path into this transcript. A
  // background programmatic activation does not claim that the reader saw it;
  // the later window-focus event will mark it read once it is visible.
  if self.window_focused {
    activated.mark_conversation_read(channel, session_id)
  } else {
    activated
  }
}

///|
/// Whether the composer draft holds nothing at all — no typed text, no
/// mention chips, and no goal being written or awaiting its marker. This is
/// the retention test (`Model::activate` keeps a conversation whose draft
/// still holds anything), not the send gate (`!draft.is_blank()`).
///
/// The goal halves count because `/goal` moves the user's text out of `task`:
/// without them a fresh conversation looks abandoned while holding the only
/// copy of a goal, and activating a neighbour would prune it away.
/// Whether this conversation is worth keeping in memory once focus moves
/// elsewhere: it has begun, or it still holds unsent draft content for its
/// workspace. Empty drafts are dropped on leave and recreated when that
/// workspace's draft is revisited.
fn Conversation::worth_keeping(self : Conversation) -> Bool {
  self.has_begun() || !self.draft_empty()
}

///|
fn Conversation::store(self : Conversation) -> @common.Uri {
  self.checkout.store
}

///|
fn Conversation::project(self : Conversation) -> @common.Uri? {
  self.checkout.location.project_id().map(_ => self.store())
}

///|
/// This conversation's worktree registry name, when it is bound to one.
fn Conversation::worktree_name(self : Conversation) -> String? {
  self.checkout.location.worktree_name()
}

///|
/// An archived transcript is display-only. Update handlers use this method
/// as the mutation gate; the read-only view is only its visible counterpart.
fn Conversation::is_archived_read_only(self : Conversation) -> Bool {
  self.record is ArchivedRecord
}

///|
fn Conversation::draft_empty(self : Conversation) -> Bool {
  self.task.is_blank() &&
  self.mentions.is_empty() &&
  self.images.is_empty() &&
  !self.composer_draft_present &&
  self.pending_semantic_submission is None &&
  !(self.controls.edit is Some(edit) && !edit.draft.is_blank()) &&
  self.controls.pending is None &&
  self.shell_commands.is_empty()
}

///|
/// Whether the conversation has actually gotten under way — a run, durable
/// transcript, local notice, or exact submission ownership. A fresh "New
/// chat" (even with a typed draft) has not; the one on screen is represented
/// by its project, while stale husks stay out of the list.
/// The highest durable sequence this conversation knows of, including
/// commits buffered above the watermark while a reload is in flight.
///
/// A request's frontier has to be this and not `watermark`: a buffered
/// commit is already in hand, so a goal marker among them sits *below* what
/// the user just asked for — and under the watermark alone it would read as
/// above it, and confirm the new request with an older record's answer.
fn Conversation::durable_frontier(self : Conversation) -> Int32 {
  let mut frontier = self.watermark
  // Both buffering states, not just the live one: `begin_transcript_reload`
  // carries a failed read's buffer forward, so a marker held there is just as
  // much already-in-hand as one held by a reload still running.
  let buffered = match self.sync {
    Reloading(buffered~, ..) | ReloadFailed(buffered~, ..) => buffered
    Synced => []
  }
  for commit in buffered {
    if commit.sequence > frontier {
      frontier = commit.sequence
    }
  }
  frontier
}

///|
fn Conversation::has_begun(self : Conversation) -> Bool {
  !(self.run is NoRun(ended=None)) ||
  self.last_run_id is Some(_) ||
  !self.messages.is_empty() ||
  !self.pending_steers.is_empty() ||
  self.worktree_name() is Some(_) ||
  // A `!` command in flight is about to become transcript.
  !self.shell_commands.is_empty()
}

///|
/// A run is in flight for this conversation — starting or open. The send
/// composer, sidebar pulse, and self-update busy check all gate on this.
fn Conversation::is_running(self : Conversation) -> Bool {
  !(self.run is NoRun(..))
}

///|
/// The sub-run lanes worth drawing: those belonging to the run that is open
/// right now. An idle conversation shows none, and a lane stranded by a
/// missing finish bracket cannot outlive its turn — the next run's lanes
/// carry the next run's id.
fn Conversation::visible_subruns(self : Conversation) -> Array[@subrun.Lane] {
  guard self.run is Open(run_id~, ..) else { return [] }
  @subrun.owned_by(self.turn.subruns, run_id)
}

///|
/// Baseline progress from the run phase and its reported step. Neither an
/// open run nor a step event is evidence of a live reasoning stream.
fn Conversation::run_heartbeat(
  self : Conversation,
) -> @transcript.RunHeartbeat? {
  let (stage, step) : (@transcript.RunStage, Int32?) = match self.run {
    NoRun(..) => return None
    Starting(..) | Open(stage=Opened, ..) => (Working, None)
    Open(stage=AtStep(step), ..) => (Working, step)
    Open(stage=Cancelling, ..) => (Stopping, None)
  }
  // A pending retry replaces the step wording; a Stop already sent still wins.
  let stage : @transcript.RunStage = if self.turn.retrying is Some(retrying) &&
    !(stage is Stopping) {
    Retrying(
      attempt=retrying.attempt,
      max_attempts=retrying.max_attempts,
      reason=retrying.reason,
    )
  } else {
    stage
  }
  Some({
    stage,
    step,
    started_ms: self.run_started_ms,
    tokens: self.turn.usage_tokens,
  })
}

///|
fn Conversation::clear_streams(self : Conversation) -> Conversation {
  {
    ..self,
    turn: {
      ..self.turn,
      live: @engine_session.Stream::empty(),
      retrying: None,
    },
  }
}

///|
fn Model::allocate_submission_id(self : Model) -> (Model, String) {
  let sequence = self.submission_sequence + 1
  (
    { ..self, submission_sequence: sequence, },
    "\{self.page_namespace}-submission-\{sequence}",
  )
}

///|
fn Conversation::enqueue_steer(
  self : Conversation,
  submission_id : String,
  run_id : String?,
  content : String,
  draft : String,
  mentions : Array[Mention],
  behavior : FollowupBehavior,
  images~ : Array[@composer.Image] = [],
) -> Conversation {
  let pending_steers = self.pending_steers.copy()
  pending_steers.push({
    submission_id,
    run_id,
    content,
    draft,
    mentions: mentions.copy(),
    images,
    behavior,
  })
  let queued_inputs = if behavior is FollowupQueue {
    let queued_inputs = self.queued_inputs.copy()
    queued_inputs.push({ id: submission_id, content, images, })
    queued_inputs
  } else {
    self.queued_inputs
  }
  { ..self, pending_steers, queued_inputs, }
}

///|
/// A queued draft stays locked until its save RPC settles, even if the run
/// consumes the queued item in the meantime.
#derive(Eq)
priv enum QueueEdit {
  Editing(id~ : String)
  Saving(id~ : String, run_id~ : String, mentions~ : Array[Mention])
  // Shell output replaced the editable draft, but the request still owns
  // the save lock until its response arrives.
  SavingDetached(id~ : String, run_id~ : String)
}

///|
fn QueueEdit::id(self : QueueEdit) -> String {
  match self {
    Editing(id~) | Saving(id~, ..) | SavingDetached(id~, ..) => id
  }
}

///|
fn Conversation::saving_queue_edit(self : Conversation) -> Bool {
  self.queue_edit is Some(Saving(..) | SavingDetached(..))
}

///|
fn Conversation::remove_queued_input(
  self : Conversation,
  id : String,
) -> (Conversation, Bool) {
  for index, item in self.queued_inputs {
    if item.id == id {
      let queued_inputs = self.queued_inputs.copy()
      ignore(queued_inputs.remove(index))
      return (
        {
          ..self,
          queued_inputs,
          queue_edit: if self.queue_edit is Some(Editing(id=edit_id)) &&
            edit_id == id {
            None
          } else {
            self.queue_edit
          },
        },
        true,
      )
    }
  }
  (self, false)
}

///|
/// What the goal editor opens on: the newest goal text this conversation
/// knows of. A set still waiting for its marker is newer than the mirror —
/// the mirror is what the record carried *before* it — so editing during
/// that window continues what was sent rather than reverting to what it was
/// about to replace.
fn Conversation::goal_draft_seed(self : Conversation) -> String {
  self.controls.seed()
}

///|
/// Whether this conversation holds an outstanding intent that only the
/// durable record can settle. A goal command is the one left: its reply
/// carries no result, so the `[goal]` marker commit is the only place its
/// outcome appears. Prompts are not here — a prompt is sent once and the
/// transcript shows what became of it.
fn Conversation::awaits_durable_proof(self : Conversation) -> Bool {
  self.controls.pending is Some(_)
}

///|
fn Conversation::has_initial_submission(
  self : Conversation,
  submission_id : String,
) -> Bool {
  self.pending_prompt is Some(pending) && pending.submission_id == submission_id
}

///|
/// Whether this exact id-bearing receipt owns this entry. The run must match
/// too: a late echo from a finished run cannot consume a newer run's steer.
fn PendingSteer::matches_receipt(
  self : PendingSteer,
  submission_id : String,
  run_id : String?,
) -> Bool {
  self.submission_id == submission_id &&
  run_id is Some(run_id) &&
  self.run_id is Some(owner) &&
  owner == run_id
}

///|
fn Conversation::acknowledge_steer(
  self : Conversation,
  submission_id : String,
  run_id : String?,
) -> (Conversation, Bool) {
  for index, input in self.pending_steers {
    if input.matches_receipt(submission_id, run_id) {
      let pending_steers = self.pending_steers.copy()
      let _ = pending_steers.remove(index)
      return ({ ..self, pending_steers, }, true)
    }
  }
  (self, false)
}

///|

///|
/// Restore a definitively refused submission without overwriting a draft the
/// user typed while the request was in flight. Recovered text is placed first,
/// followed by the newer draft; mention chips retain both submissions' order.
fn Conversation::restore_submission(
  self : Conversation,
  draft : String,
  submitted_mentions : Array[Mention],
  submitted_images : Array[@composer.Image],
  submitted_pdf_edits~ : Array[@mention_context.PdfManualEdit] = [],
) -> Conversation {
  let task = if self.task.is_empty() {
    draft
  } else if draft.is_empty() || self.task == draft {
    self.task
  } else {
    draft + "\n\n" + self.task
  }
  let mentions = [..submitted_mentions, ..self.mentions]
  let pdf_manual_edits = @mention_context.compose_pdf_manual_edits(
    submitted_pdf_edits,
    self.pdf_manual_edits,
  )
  {
    ..self,
    task,
    mentions,
    images: [..submitted_images, ..self.images],
    pdf_manual_edits,
  }
}

///|
/// Retire one definitively refused local submission and restore its composer
/// draft. The refusal itself is the caller's to report: no durable event will
/// ever carry it, so it is a toast, and the text is back in the composer where
/// the user can act on it.
fn Conversation::reject_steer(
  self : Conversation,
  submission_id : String,
  run_id : String?,
) -> (Conversation, Bool) {
  for index, input in self.pending_steers {
    if input.matches_receipt(submission_id, run_id) {
      let pending_steers = self.pending_steers.copy()
      let _ = pending_steers.remove(index)
      let (submitted_pdf_edits, _) = @mention_context.split_pdf_manual_edits(
        input.content,
      )
      return (
        { ..self, pending_steers, }.restore_submission(
          input.draft,
          input.mentions,
          input.images,
          submitted_pdf_edits~,
        ),
        true,
      )
    }
  }
  (self, false)
}

///|
/// Retire the prompt in flight because the host definitively refused it, and
/// put its draft back in the composer. The prompt was not written, so this is
/// news rather than a guess — the one outcome `pending_prompt` exists for.
fn Conversation::reject_pending_prompt(
  self : Conversation,
  submission_id : String,
) -> (Conversation, Bool) {
  guard self.pending_prompt is Some(pending) &&
    pending.submission_id == submission_id else {
    return (self, false)
  }
  (
    {
      ..self.without_provisional_prompt(pending.submission_id),
      pending_prompt: None,
    }.restore_submission(
      pending.draft,
      pending.mentions,
      pending.images,
      submitted_pdf_edits=pending.pdf_manual_edits,
    ),
    true,
  )
}

///|
/// Retire the prompt in flight without recovering anything. Every ending that
/// is not a definite refusal comes here: the host answered, or the answer can
/// no longer arrive. Either way the draft's job is done — see
/// `Conversation::pending_prompt`.
fn Conversation::settle_pending_prompt(
  self : Conversation,
  submission_id : String,
  admitted~ : Bool = false,
) -> (Conversation, Bool) {
  guard self.pending_prompt is Some(pending) &&
    pending.submission_id == submission_id else {
    return (self, false)
  }
  let next = if admitted {
    self
  } else {
    self.without_provisional_prompt(submission_id)
  }
  ({ ..next, pending_prompt: None, }, true)
}

///|
/// Forget submissions whose transient acknowledgement cannot cross a
/// reconnect. Optimistic queue rows remain visible: the Desktop engine may
/// already hold them, and a later action or promoted Started boundary settles
/// their actual state without putting uncommitted text in the transcript.
fn Conversation::forget_awaiting_inputs(self : Conversation) -> Conversation {
  if self.pending_steers.is_empty() && self.pending_prompt is None {
    return self
  }
  let pending_steers : Array[PendingSteer] = []
  let next = match self.pending_prompt {
    Some(pending) => self.without_provisional_prompt(pending.submission_id)
    None => self
  }
  { ..next, pending_steers, pending_prompt: None, }
}

///|
/// Forget receipt-driven steers owned by this exact run. Queue-add requests
/// keep waiting for their direct host reply: unlike a steer receipt, that
/// reply can still arrive after the run's terminal event.
fn Conversation::forget_steers_for_run(
  self : Conversation,
  run_id : String,
) -> Conversation {
  let pending_steers = self.pending_steers.filter(input => {
    !(input.behavior is FollowupSteer &&
    input.run_id is Some(owner) &&
    owner == run_id)
  })
  if pending_steers.length() == self.pending_steers.length() {
    return self
  }
  { ..self, pending_steers, }
}

///|
/// Apply one durable commit's item to the transcript. Returns
/// whether the durable transcript visibly changed: a tool result can now fill
/// an existing call row without increasing the array length.
fn Conversation::apply_commit(
  self : Conversation,
  sequence : Int32,
  item : @protocol.SessionItem,
  ts? : Double,
) -> (Bool, Conversation) {
  // The exact user commit replaces our local bubble. Only the start receipt
  // can settle the RPC and its recoverable draft.
  let messages = self.messages.copy()
  let changed = @transcript.apply_session_item(messages, item, ts?, sequence~)
  // A `[goal]` marker commit is the durable confirmation of a goal
  // set/clear/block — the only writer of the mirror the banner renders.
  let goal_marker = if item is @protocol.RuntimeNotice(notice) {
    @transcript.goal_marker(notice.content)
  } else {
    None
  }
  let controls = if goal_marker is Some(marker) {
    self.controls.restore_goal(
      @transcript.apply_goal_marker(self.controls.goal, marker),
      [(sequence, marker)],
    )
  } else {
    self.controls
  }
  let conv = { ..self, controls, messages, }.record_user_submission(item)
  (changed, conv)
}

///|
/// Start one reload unless this conversation already has a request in flight.
/// Tokens come from the model rather than the conversation: a pruned or
/// archived conversation can therefore be recreated without accepting a late
/// reply issued to its earlier incarnation. Buffered commits from an exhausted
/// retry round carry into the next one.
fn Model::begin_transcript_reload(
  self : Model,
  conv : Conversation,
) -> (Model, Int32?) {
  let buffered : Array[BufferedCommit] = match conv.sync {
    Reloading(..) => return (self.replace_conversation(conv), None)
    Synced => []
    ReloadFailed(buffered~, ..) => buffered.copy()
  }
  let generation = self.transcript_request_generation + 1
  (
    {
      ..self.replace_conversation({
        ..conv,
        sync: Reloading(
          generation~,
          attempt=1,
          buffered~,
          reload_after_current=false,
        ),
      }),
      transcript_request_generation: generation,
    },
    Some(generation),
  )
}

///|
/// Require a snapshot whose read cut starts after the current transition.
/// An existing read stays single-flight but is followed by one fresh
/// generation; otherwise start that generation now.
fn Model::ensure_transcript_reload_after_current(
  self : Model,
  conv : Conversation,
) -> (Model, Int32?) {
  match conv.sync {
    Reloading(generation~, attempt~, buffered~, reload_after_current=false) =>
      (
        self.replace_conversation({
          ..conv,
          sync: Reloading(
            generation~,
            attempt~,
            buffered~,
            reload_after_current=true,
          ),
        }),
        None,
      )
    Reloading(reload_after_current=true, ..) =>
      (self.replace_conversation(conv), None)
    Synced | ReloadFailed(..) => self.begin_transcript_reload(conv)
  }
}

///|
/// Buffer a commit while a snapshot generation is unresolved. The array is
/// copied so earlier Rabbita model snapshots remain immutable. Buffered
/// terminals do not advance the applied terminal frontier: an earlier
/// non-terminal must still capture the frontier that preceded it when the
/// sorted buffer is eventually drained.
fn Conversation::buffer_commit(
  self : Conversation,
  commit : BufferedCommit,
) -> Conversation {
  match self.sync {
    Reloading(generation~, attempt~, buffered~, reload_after_current~) => {
      let buffered = buffered.copy()
      buffered.push(commit)
      {
        ..self,
        sync: Reloading(generation~, attempt~, buffered~, reload_after_current~),
      }
    }
    ReloadFailed(generation~, buffered~) => {
      let buffered = buffered.copy()
      buffered.push(commit)
      { ..self, sync: ReloadFailed(generation~, buffered~), }
    }
    Synced => self
  }
}

///|
/// Whether this client has already applied or buffered a durable sequence.
/// The store may rebroadcast a commit, so callers that attach one-time work
/// to its first observation must check both the applied watermark and the
/// unresolved snapshot buffer.
fn Conversation::has_seen_durable_sequence(
  self : Conversation,
  sequence : Int32,
) -> Bool {
  if sequence <= self.watermark {
    return true
  }
  match self.sync {
    Reloading(buffered~, ..) | ReloadFailed(buffered~, ..) =>
      buffered.any(commit => commit.sequence == sequence)
    Synced => false
  }
}

///|
/// Adopt a fresh `session.load` snapshot: it replaces the durable transcript
/// wholesale, preserves client-local notices, and drains commits buffered
/// while the read was in flight. The caller has already checked generation
/// and watermark monotonicity. Returns whether buffered commits from beyond
/// the snapshot failed to connect — a remaining gap answered by a new read.
fn Conversation::adopt_snapshot(
  self : Conversation,
  items : Array[@transcript.TranscriptItem],
  watermark : Int32,
  user_submissions~ : Array[String],
  goal~ : @transcript.GoalStanding?,
  goal_markers~ : Array[(Int32, @transcript.GoalMarker)],
) -> (Conversation, Bool) {
  let (generation, pending, reload_after_current) = match self.sync {
    Reloading(generation~, buffered~, reload_after_current~, ..) =>
      (generation, buffered.copy(), reload_after_current)
    _ => return (self, false)
  }
  // Sequence order, whatever the arrival order was.
  pending.sort_by((a, b) => a.sequence - b.sequence)
  let mut conv : Conversation = {
    ..self,
    controls: self.controls.restore_goal(goal, goal_markers),
    prompt_previews: self.prompt_previews.filter(prompt => {
      !user_submissions.contains(prompt.submission_id)
    }),
    seen_user_submissions: user_submissions.copy(),
    messages: items,
    watermark,
    sync: Synced,
  }
  let leftover : Array[BufferedCommit] = []
  for commit in pending {
    if commit.sequence <= conv.watermark {
      conv = conv.record_user_submission(commit.item)
      continue
    }
    if commit.sequence == conv.watermark + 1 && leftover.is_empty() {
      let (_, next) = conv.apply_commit(
        commit.sequence,
        commit.item,
        ts?=commit.ts,
      )
      conv = { ..next, watermark: commit.sequence, }
    } else {
      leftover.push(commit)
    }
  }
  if !leftover.is_empty() {
    ({ ..conv, sync: ReloadFailed(generation~, buffered=leftover), }, true)
  } else if !reload_after_current &&
    conv.pending_prompt is None &&
    !conv.is_running() {
    // A closed run can end without recording its prompt. Only the final
    // snapshot can establish that absence once all buffered commits apply.
    ({ ..conv, prompt_previews: [], }, false)
  } else {
    (conv, false)
  }
}

///|
/// Severity of a status, used only to pick a CSS accent class.
priv enum StatusKind {
  Neutral
  Ok
  Warn
  Danger
}

///|
fn StatusKind::css(self : StatusKind) -> String {
  match self {
    Neutral => ""
    Ok => "ok"
    Warn => "warn"
    Danger => "danger"
  }
}

///|
/// How a run ended, parsed from the engine's wire status. An unrecognized
/// wire value survives as `Unknown` — a newer engine's statuses still get a
/// label, they just fall on the cautious side of every typed split.
#derive(Eq)
priv enum RunOutcome {
  Completed
  ContextYield
  Aborted
  RunFailed
  MaxStepsExhausted
  Unknown(String)
}

///|
fn RunOutcome::parse(wire : String) -> RunOutcome {
  match wire {
    "finished" => Completed
    "context_yield" => ContextYield
    "aborted" => Aborted
    "failed" => RunFailed
    "max_steps_exhausted" => MaxStepsExhausted
    other => Unknown(other)
  }
}

///|
fn RunOutcome::label(
  self : RunOutcome,
  locale~ : @i18n.Locale = English,
) -> String {
  match locale {
    SimplifiedChinese =>
      return match self {
        Completed => "已完成"
        ContextYield => "已达上下文上限"
        Aborted => "已中止"
        RunFailed => "失败"
        MaxStepsExhausted => "已达最大步数"
        Unknown(wire) => if wire.is_blank() { "已结束" } else { wire }
      }
    TraditionalChinese =>
      return match self {
        Completed => "已完成"
        ContextYield => "已達上下文上限"
        Aborted => "已中止"
        RunFailed => "失敗"
        MaxStepsExhausted => "已達最大步數"
        Unknown(wire) => if wire.is_blank() { "已結束" } else { wire }
      }
    Japanese =>
      return match self {
        Completed => "完了"
        ContextYield => "コンテキスト上限に到達"
        Aborted => "中止済み"
        RunFailed => "失敗"
        MaxStepsExhausted => "最大ステップ数に到達"
        Unknown(wire) => if wire.is_blank() { "終了済み" } else { wire }
      }
    English => ()
    Spanish =>
      return match self {
        Completed => "Finalizado"
        ContextYield => "Límite de contexto alcanzado"
        Aborted => "Cancelado"
        RunFailed => "Falló"
        MaxStepsExhausted => "Máximo de pasos alcanzado"
        Unknown(wire) => if wire.is_blank() { "Terminado" } else { wire }
      }
  }
  match self {
    Completed => "Finished"
    ContextYield => "Context limit reached"
    Aborted => "Aborted"
    RunFailed => "Failed"
    MaxStepsExhausted => "Max steps exhausted"
    // An empty wire status reads as a plain finish, like `parse`'s inverse.
    Unknown(wire) => if wire.is_blank() { "Finished" } else { wire }
  }
}

///|
/// What the top bar shows, purely a display projection: `display_status`
/// derives it per render from the bridge state, the active conversation's
/// run phase, and the settings — nothing stores a `Status`, so the label and
/// its severity cannot drift from the state they describe.
priv enum Status {
  WaitingBridge
  Reconnecting
  Ready
  Loading
  ReadOnly
  SetupRequired
  ApiKeyRequired
  Running
  Cancelling
  // The engine's 1-based step counter; `None` for an engine build that does
  // not number its steps.
  Step(Int32?)
  Failed
  Errored
  Finished(RunOutcome)
  Unavailable(String)
}

///|
fn Status::label(self : Status, locale~ : @i18n.Locale = English) -> String {
  match self {
    WaitingBridge => shell_text(locale, StatusWaitingBridge)
    Reconnecting => shell_text(locale, StatusReconnecting)
    Ready => shell_text(locale, StatusReady)
    Loading => shell_text(locale, LoadingConversation)
    ReadOnly => shell_text(locale, ArchivedReadOnly)
    SetupRequired => shell_text(locale, StatusSetupRequired)
    ApiKeyRequired => shell_text(locale, StatusApiKeyRequired)
    Running => shell_text(locale, StatusRunning)
    Cancelling => shell_text(locale, StatusCancelling)
    Step(step) => shell_text(locale, StatusStep(step))
    Failed => shell_text(locale, StatusFailed)
    Errored => shell_text(locale, StatusErrored)
    Finished(outcome) => outcome.label(locale~)
    Unavailable(message) => message
  }
}

///|
fn Status::kind(self : Status) -> StatusKind {
  match self {
    WaitingBridge | Reconnecting | Loading | ReadOnly => Neutral
    Ready => Ok
    SetupRequired | ApiKeyRequired | Running | Cancelling | Step(_) => Warn
    Failed | Errored | Unavailable(_) => Danger
    Finished(outcome) => if outcome is Completed { Ok } else { Warn }
  }
}
