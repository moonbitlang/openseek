///|
fn Model::native_editor_presentation(
  self : Model,
) -> @composer.NativeEditorPresentation {
  guard self.screen is Chat &&
    self.navigation.phase is Active &&
    (!@mobile_shell.composer_cloud_only() || self.cloud_selected()) &&
    !self.sidebar_open() &&
    !self.file_panel_visible() &&
    !(self.terminal_panel_visible() && self.terminal_panel.maximized) &&
    self.quote_screen() is Some(_) else {
    return Hidden
  }
  let sending = match self.selected_conversation {
    Some(CloudSelection(session~, ..))
    | Some(CloudDraftSelection(id=session, ..)) =>
      self.cloud.conversations
      .get(session)
      .map_or(false, conversation => conversation.is_sending_prompt())
    Some(HostSelection(_)) =>
      self
      .active_conversation()
      .map_or(false, conv => conv.pending_prompt is Some(_))
    None => false
  }
  Editing(sending~)
}

///|
fn Model::composer_shell_availability(
  self : Model,
  enabled : Bool,
) -> @composer.ShellAvailability {
  if !enabled {
    @composer.ShellOff
  } else if self.supports_terminal() {
    @composer.ShellAvailable
  } else {
    @composer.ShellUnavailable
  }
}

///|
/// One stable composer slot shared by both conversation providers.
fn Model::connection_banner(self : Model) -> @composer.ContextComponent {
  @composer.ConnectionBanner(
    device_name=if !self.is_desktop &&
      self.focused_device() is Some(device) &&
      device.reconnect_failures > 0 {
      Some(self.focused_device_name())
    } else {
      None
    },
  )
}

///|
fn Conversation::composer_disabled(self : Conversation) -> Bool {
  self.run is Starting(..) ||
  self.pending_semantic_submission is Some(_) ||
  self.saving_queue_edit()
}

///|
/// Project the root application state into the composer's fixed package
/// boundary. This method is the only place where composer availability and
/// surrounding root-owned presentation are derived from `Model`.
///
/// The component stays mounted while onboarding is on screen — the root view
/// simply does not place it — so a model with no conversation projects a
/// dormant composer rather than inventing one to draft against.
fn Model::composer_input(self : Model) -> @composer.Input {
  let input = if self.cloud_composer_input() is Some(input) {
    input
  } else if self.active_conversation() is Some(conv) {
    self.host_composer_input_for(conv)
  } else {
    return self.dormant_composer_input()
  }
  // Keep the old draft intact until the chosen project owns the composer.
  // Background command results still use their own conversation's input.
  guard self.pending_project_adoption is Some(_) else { return input }
  {
    ..input,
    presentation: {
      ..input.presentation,
      disabled: true,
      primary_action: match input.presentation.primary_action {
        @composer.Send(..) => @composer.Send(available=false)
        other => other
      },
    },
  }
}

///|
/// Project one explicit Host conversation into `@composer.Input` without
/// mutating selection state. Conversations on non-focused devices cannot send
/// because host API/follow-up settings are mirrored for the focused device.
fn Model::host_composer_input_for(
  self : Model,
  conv : Conversation,
) -> @composer.Input {
  let checkout = self.conversation_placement(conv)
  let owner : @interop.ConversationKey = {
    channel: conv.device,
    session: conv.session_id,
  }
  let identity : @composer.Identity = {
    owner: @interop.Host(owner),
    archive_generation: self.composer_entry_changes.length(),
  }
  let checkout_ready = checkout is Some(value) && value.is_ready()
  let queue_save_pending = conv.saving_queue_edit()
  let semantic_selection_pending = conv.pending_semantic_submission is Some(_)
  // Sending needs a live engine and a workspace to run in — nothing about the
  // transcript. The record is what the turn writes, not a precondition for
  // starting one, so a reload in flight or a failed one never gates Send.
  let root_ready = self.focused == conv.device &&
    !self.draft_project_missing(conv) &&
    conv.prompt_ready() &&
    self.bridge_state() is Connected &&
    self.api_ready() &&
    self.conversation_model_ready(conv.engine_model) &&
    checkout_ready
  let primary_action : @composer.PrimaryAction = if conv.is_running() {
    @composer.Running(
      queue_available=true,
      steer_available=root_ready &&
        !semantic_selection_pending &&
        conv.run is Open(stage~, ..) &&
        !(stage is Cancelling),
      can_stop=can_stop(conv),
      submit=if conv.queue_edit is Some(_) {
        @composer.SaveQueue
      } else if self.followup_behavior() is FollowupQueue {
        @composer.Queue
      } else {
        @composer.Steer
      },
    )
  } else {
    @composer.Send(
      available=root_ready &&
        !semantic_selection_pending &&
        !queue_save_pending &&
        conv.controls.compaction is NotCompacting,
    )
  }
  let status : Array[@composer.StatusComponent] = [
    @composer.ModelStatus(self.openseek_model_chip(conv)),
  ]
  if self.openseek_reasoning_chip(conv) is Some(control) {
    status.push(@composer.ReasoningStatus(control))
  }
  status.push(
    @composer.ApprovalStatus({
      mode: self.approval_for(conv.device, conv.session_id),
      open: self.select_menu is Some(OpenSeekApprovalMenu),
      enabled: !conv.is_running(),
    }),
  )
  if !self.session_tray_editable() {
    if conv.git_presentation(allow_links=!self.is_domestic_web())
      is Some(presentation) {
      status.push(
        @composer.GitStatus({ presentation, open: self.git_details_open, }),
      )
    }
    if self.worktree_control(conv) is Some(control) {
      status.push(@composer.WorktreeStatus(control))
    }
  }
  // The composer owns the stable container and every context view. The root
  // projects only typed state, so no caller-owned DOM or command can alter
  // the component's child ordering.
  let context : Array[@composer.ContextComponent] = [
    self.connection_banner(),
    // Sub-runs dock here rather than at the transcript's tail: a child turn's
    // progress is live run status that no durable event describes, and the
    // scroller shows only what the record can place. The plan is the mirror
    // image: it is durable, so it stays in the transcript.
    @composer.SubrunDock(lanes=conv.visible_subruns()),
  ]
  // The BYOK reminder: readiness is otherwise folded silently into Send's
  // availability, and the top-bar status is owned by the run state — without
  // this notice a dismissed setup modal leaves a greyed Send with no
  // explanation and no way back to the form.
  if !conv.prompt_ready() {
    context.push(
      @composer.ApiSetupNotice(
        text=self
          .host_settings_error()
          .unwrap_or(@settings.text(self.locale, LoadingSettings)),
      ),
    )
  }
  // A model this host cannot run is not swapped for another one behind the
  // user's back: Send stays out of reach until the entry is re-added, one of
  // the endpoint's own models is picked, or the provider changes back.
  if self.api_setup_banner_visible() {
    let text = if self.api_provider() is MoonBit365 {
      shell_text(self.locale, NoMoonBit365Account)
    } else if self.api_provider() is OpenAIOAuth {
      let oauth = self.openai_oauth()
      let host_signed_in = self
        .host_settings()
        .map_or(false, settings => settings.endpoint.key_saved())
      if (oauth.loaded && oauth.signed_in) ||
        (host_signed_in && oauth.status_unavailable()) {
        @settings.text(self.locale, OpenAIOAuthModelsMissingNotice)
      } else {
        shell_text(self.locale, NoOpenAIOAuthAccount)
      }
    } else if self.settings_status() is SetupRequired {
      shell_text(self.locale, NoEndpoint)
    } else if self.api_provider() is Glm {
      shell_text(self.locale, NoGlmKey)
    } else if self.api_provider() is OpenRouter {
      shell_text(self.locale, NoOpenRouterKey)
    } else {
      shell_text(self.locale, NoDeepSeekKey)
    }
    context.push(@composer.ApiSetupNotice(text~))
  } else if self.bridge_state() is Connected && self.host_settings_loaded() {
    match self.model_availability(conv.engine_model) {
      ModelEntryDeleted =>
        context.push(
          @composer.ApiSetupNotice(
            text=@settings.text(self.locale, ModelDeletedNotice),
          ),
        )
      ModelNotOnEndpoint =>
        context.push(
          @composer.ApiSetupNotice(
            text=if self.api_provider() is Custom {
              @settings.text(self.locale, ModelNotOnEndpointNotice)
            } else {
              @settings.text(self.locale, ModelNotOnProviderNotice)
            },
          ),
        )
      ModelNoneSaved =>
        if self.api_provider() is OpenAIOAuth {
          if self.openai_oauth().loaded {
            context.push(
              @composer.ApiSetupNotice(
                text=@settings.text(self.locale, OpenAIOAuthModelsMissingNotice),
              ),
            )
          }
        } else {
          context.push(
            @composer.ApiSetupNotice(
              text=@settings.text(self.locale, CustomModelsMissingNotice),
            ),
          )
        }
      ModelReady => ()
    }
  }
  if self.balance_notice() is Some(notice) {
    context.push(notice)
  }
  if self.moonbit365_privacy_notice_visible() {
    context.push(@composer.MoonBit365PrivacyNotice)
  }
  // First among the notices, because it is the only one the turn is waiting
  // on: everything else here is advice, and this is a question with a tool
  // blocked behind it.
  if conv.pending_approval is Some(pending) {
    context.push(
      @composer.ApprovalRequest({
        id: pending.id,
        tool_name: pending.tool_name,
        detail: pending.detail,
        target_label: if pending.tool_name == "session.send" &&
          self.focused_device() is Some(device) &&
          device.sessions.iter().find_first(item => item.id == pending.detail)
          is Some(item) {
          item.title
        } else {
          None
        },
        body: pending.body,
        answered: pending.answered,
      }),
    )
  }
  let steering = conv.pending_steers.filter(input => {
    input.behavior is FollowupSteer
  })
  if !steering.is_empty() {
    context.push(
      @composer.PendingSteerPanel(
        items=steering.map(steer => {
          id: steer.submission_id,
          content: user_display_text(steer.content) +
          (if steer.images.is_empty() { "" } else { " [Image]" }),
        }),
      ),
    )
  }
  let queued_items : Array[@composer.QueuedInput] = []
  let interactive = conv.run is Open(stage~, ..) && !(stage is Cancelling)
  for item in conv.queued_inputs {
    if steering.any(input => input.submission_id == item.id) {
      continue
    }
    let queueing = conv.pending_steers.any(input => {
      input.behavior is FollowupQueue && input.submission_id == item.id
    })
    queued_items.push({
      id: item.id,
      content: user_display_text(item.content) +
      (if item.images.is_empty() { "" } else { " [Image]" }),
      state: if queueing {
        @composer.Queueing
      } else {
        @composer.Queued(
          editing=conv.queue_edit is Some(edit) && edit.id() == item.id,
          interactive~,
          steer_available=true,
        )
      },
    })
  }
  if !queued_items.is_empty() {
    context.push(
      @composer.QueuedInputPanel(
        items=queued_items,
        enabled=!queue_save_pending,
      ),
    )
  }
  if !conv.shell_commands.is_empty() {
    context.push(
      @composer.ShellCommandsRunning(
        commands=conv.shell_commands,
        show_terminal=self.supports_terminal(),
      ),
    )
  }
  match conv.controls.compaction {
    Requested | Compacting =>
      context.push(@composer.CompactionNotice(queued=false))
    Queued => context.push(@composer.CompactionNotice(queued=true))
    NotCompacting => ()
  }
  // A turn that stops at the model's context ceiling ends without an answer
  // in the transcript: the engine checkpoints instead of replying, and the
  // next turn carries the work on from that summary. Say so where the person
  // is about to type, next to the offer that sends the next turn.
  if conv.run is NoRun(ended~) &&
    ended is Some(RunFinished(ContextYield)) &&
    conv.controls.compaction is NotCompacting {
    context.push(
      @composer.ContextYieldNotice(
        continue_available=root_ready && conv.draft_empty(),
      ),
    )
  }
  match checkout {
    None if conv.checkout.location.is_independent() &&
      self.device_state(conv.device) is Some(dev) =>
      match dev.directory_for(conv.session_id) {
        Some(Missing) =>
          context.push(
            @composer.ConversationDirectoryNotice(
              text=tray_text(
                self.locale,
                "The conversation folder is missing. Creating an empty folder won't restore its files.",
                "对话目录已丢失。创建空目录无法恢复原有文件。",
                "對話目錄已遺失。建立空目錄無法還原原有檔案。",
                "会話フォルダーが見つかりません。空のフォルダーを作成してもファイルは復元されません。",
                "Falta la carpeta de la conversación. Crear una carpeta vacía no recuperará los archivos.",
              ),
              button=tray_text(
                self.locale,
                "Create empty folder",
                "创建空目录",
                "建立空目錄",
                "空のフォルダーを作成",
                "Crear carpeta vacía",
              ),
              recreate=true,
            ),
          )
        Some(Unavailable(message)) =>
          context.push(
            @composer.ConversationDirectoryNotice(
              text=message,
              button=tray_text(
                self.locale,
                "Retry",
                "重试",
                "重試",
                "再試行",
                "Reintentar",
              ),
              recreate=false,
            ),
          )
        _ => ()
      }
    None => context.push(@composer.WorktreePlacementNotice)
    Some(@interop.MissingWorktree(..)) =>
      if self.worktree_recovery(identity.owner) is Some(notice) {
        context.push(@composer.MissingWorktreeNoticeComponent(notice))
      }
    Some(_) => ()
  }
  let file_index = self.composer_file_index()
  {
    identity,
    draft: { images: conv.images, task: conv.task, mentions: conv.mentions, },
    // The outer run heartbeat and child-run lanes are both typed live status,
    // rendered by the composer above the draft rather than persisted into the
    // transcript.
    goal: conv.controls.input(),
    toolbar_commands: if @mobile_shell.owns(ComposerPickers) {
      NativePickers
    } else if self.mobile || self.native_sidebar {
      NoPickers
    } else {
      DesktopPickers
    },
    slash_commands: self.openseek_commands(
      editing_queue=conv.queue_edit is Some(_),
    ),
    // Editing a queued message rewrites that message; it never runs one.
    shell: self.composer_shell_availability(conv.queue_edit is None),
    history: conv.sent_prompts(shell=conv.queue_edit is None),
    workspace: self.conversation_composer_workspace(conv),
    cloud_access: None,
    staged_attachments: [],
    installed_skills: self.composer_skills(Host(self.focused)),
    context_generation: self.composer_context_generation,
    turn_id: match conv.run {
      Open(run_id~, ..) => Some(run_id)
      _ => None
    },
    submission_sequence: self.submission_sequence,
    detach_pending_submission: false,
    entry_changes: self.composer_entry_changes,
    prediction: conv.prediction,
    prediction_source: if self.screen is Chat &&
      root_ready &&
      conv.run is NoRun(ended~) &&
      conv.controls.compaction is NotCompacting &&
      conv.queued_inputs.is_empty() &&
      conv.pending_steers.is_empty() &&
      conv.shell_commands.is_empty() &&
      conv.controls.edit is None &&
      conv.queue_edit is None &&
      conv.watermark > 0 {
      @engine_session.prediction_source(
        conv.prediction,
        conv.watermark,
        completed=ended is Some(RunFinished(Completed)),
      )
    } else {
      None
    },
    file_candidates: self.file_search().candidates,
    open_files: self.live_editor_files(),
    active_file: self.active_workspace_file(),
    file_index,
    presentation: {
      // Custom models accept images by default; OpenAI OAuth uses live model
      // metadata; built-in tiers keep their route rule.
      images_enabled: self.conversation_model_ready(conv.engine_model) &&
      (if self.api_provider() is OpenAIOAuth {
        find_openai_oauth_model(self.openai_oauth().models, conv.engine_model)
        .map(entry => entry.supports_images)
        .unwrap_or(false)
      } else {
        conv.engine_model is Custom(_) ||
        (
          conv.engine_model is Deepseek(V4Flash) &&
          self.api_provider() is (Deepseek | MoonBit365 | Custom)
        )
      }),
      context,
      status,
      placeholder: if conv.controls.edit is Some(_) {
        shell_text(self.locale, GoalPlaceholder)
      } else if conv.queue_edit is Some(_) {
        shell_text(self.locale, EditQueuePlaceholder)
      } else if conv.is_running() {
        if self.followup_behavior() is FollowupQueue {
          shell_text(self.locale, QueuePlaceholder)
        } else {
          shell_text(self.locale, SteerPlaceholder)
        }
      } else {
        shell_text(self.locale, AskPlaceholder)
      },
      disabled: conv.composer_disabled(),
      starting: conv.run is Starting(..),
      primary_action,
    },
  }
}

///|
/// The file-index lifecycle is a root-owned fact shared by every composer
/// instance. Each component keeps its own draft and completion state while
/// observing this one authoritative index epoch.
fn Model::composer_file_index(self : Model) -> @composer.FileIndex {
  match self.file_panel.index {
    @fileeditor.IndexEmpty =>
      @composer.FileIndexEmpty(epoch=self.file_panel.request_epoch)
    @fileeditor.IndexLoading(_) =>
      @composer.FileIndexLoading(epoch=self.file_panel.request_epoch)
    @fileeditor.IndexReady(truncated~, ..) =>
      @composer.FileIndexReady(epoch=self.file_panel.request_epoch, truncated~)
    @fileeditor.IndexFailed =>
      @composer.FileIndexFailed(epoch=self.file_panel.request_epoch)
  }
}

///|
/// The composer with nothing to compose in: no draft, no goal, no checkout,
/// and no way to send. Every action it could still emit carries the owner
/// identity below, which resolves to no conversation and is dropped.
fn Model::dormant_composer_input(self : Model) -> @composer.Input {
  {
    identity: {
      owner: @interop.Host({
        channel: self.focused,
        session: self.active_session,
      }),
      archive_generation: self.composer_entry_changes.length(),
    },
    draft: { images: [], task: "", mentions: [], },
    goal: { draft: None, standing: None, pending: None, },
    toolbar_commands: NoPickers,
    slash_commands: [],
    shell: @composer.ShellOff,
    history: [],
    workspace: None,
    cloud_access: None,
    staged_attachments: [],
    installed_skills: self.composer_skills(Host(self.focused)),
    context_generation: self.composer_context_generation,
    turn_id: None,
    submission_sequence: self.submission_sequence,
    detach_pending_submission: false,
    entry_changes: self.composer_entry_changes,
    prediction_source: None,
    prediction: None,
    file_candidates: [],
    open_files: [],
    active_file: None,
    file_index: self.composer_file_index(),
    presentation: {
      images_enabled: false,
      context: [],
      status: if self.cloud_selected() && self.session_tray_editable() {
        self.cloud_draft_default_status()
      } else {
        []
      },
      placeholder: if self.session_tray_editable() {
        if self.cloud_selected() && self.cloud_account() is None {
          tray_text(
            self.locale,
            "Sign in above to start a Cloud conversation, or choose another environment below…",
            "请先在上方登录以使用 Cloud，或在下方切换运行环境…",
            "請先在上方登入以使用 Cloud，或在下方切換執行環境…",
            "上でサインインして Cloud を使用するか、下で実行環境を切り替えてください…",
            "Inicia sesión arriba para usar Cloud, o elige otro entorno abajo…",
          )
        } else {
          tray_text(
            self.locale,
            "Choose a project folder below to start a conversation…",
            "请先在下方选择项目文件夹以开始新对话…",
            "請先在下方選擇專案資料夾以開始新對話…",
            "下でプロジェクトフォルダを選択して会話を開始してください…",
            "Elige una carpeta de proyecto abajo para iniciar una conversación…",
          )
        }
      } else {
        ""
      },
      disabled: true,
      starting: false,
      primary_action: @composer.Send(available=false),
    },
  }
}

///|
/// The prompts the user sent in this conversation, oldest first, in the form
/// the composer shows them again: typed text with chip markers, no envelopes.
/// A `!` command comes back as the `!command` draft that ran it, but only where
/// the composer runs those (`shell`), and a prompt that itself starts with `!`
/// is left out: recalled without the chips or images it may have carried, it
/// would read as a shell command. A prompt repeating the one before it is left
/// out too.
fn Conversation::sent_prompts(
  self : Conversation,
  shell~ : Bool,
) -> Array[String] {
  let prompts : Array[String] = []
  fn push_prompt(content : @deepseek.Content) {
    let text = content.text()
    let shown = if @command_context.parse(text) is Some(result) {
      if !shell {
        return
      }
      "!\{result.command}"
    } else {
      let shown = user_display_text(text)
      if shown.has_prefix("!") {
        return
      }
      shown
    }
    if !shown.is_blank() && prompts.last() != Some(shown) {
      prompts.push(shown)
    }
  }
  for item in self.messages {
    guard item.kind is User(content~) else { continue }
    push_prompt(content)
  }
  for prompt in self.prompt_previews {
    if prompt.composer_draft().user_item() is User(content~) {
      push_prompt(content)
    }
  }
  prompts
}

///|
/// What `/ultrareview [focus]` sends. It ends on `Focus:`, which the text typed
/// after the command completes.
const UltrareviewPrompt : String =
  // language = markdown
  #|Review the changes on this branch with the bundled review swarm.
  #|
  #|1. Use git to find the merge base of HEAD with the default branch.
  #|2. Call the `mbtx` tool with `filename: "@builtin/review.mbtx"` and `args: ["--swarm", "--sha", <merge base>, "--", <criteria>]`. The criteria are the Focus text below or, when it is empty, "The changes since that base are correct, well-structured and tested."
  #|3. Wait for the job with `job_wait` and read it with `job_output`; a job that failed on a blocker still has its findings there. Report the merged findings: verified ones first, then unverified ones, then the refuted list.
  #|
  #|Focus:

///|
/// What `/simplify [focus]` sends. It ends on `Focus:`, which the text typed
/// after the command completes.
const SimplifyPrompt : String =
  // language = markdown
  #|Sweep this repository for safe simplifications with the bundled simplify workflow.
  #|
  #|1. Call `mbtx` with `filename: "@builtin/simplify.mbtx"` and `ptc: true`. For `/simplify --help`, pass `["--help"]` and show the returned usage. A bare `/simplify` takes no args.
  #|   Pass a leading width (1-16) first. Preserve workflow options in order: `--scouts N`, `--max-prs N`, `--rounds N`, `--pr`, `--no-pr`, and each `--path DIR`. Keep each value in its own argument, including paths containing spaces. Put focus text after `--` and treat everything after an explicit `--` as focus.
  #|   For example, `/simplify 4 --path "core libs" --no-pr -- pattern matching` uses `["4", "--path", "core libs", "--no-pr", "--", "pattern matching"]`.
  #|2. Wait for the job with `job_wait` and read it with `job_output`. Report the base branch and commit the sweep used. If preflight fails, report why and stop. Leave the session checkout as it is.
  #|3. Report the stop reason, remaining package count, pull requests it opened, rejected changes, skipped packages and their reasons. Include worker and reviewer validation issues for each affected package, even after a successful retry or an accepted review.
  #|
  #|Focus:

///|
/// What `/shrink [focus]` sends. It ends on `Focus:`, which the text typed
/// after the command completes.
const ShrinkPrompt : String =
  // language = markdown
  #|Shrink this repository's public API to a fixed point with the bundled shrink workflow.
  #|
  #|1. Call the `mbtx` tool with `filename: "@builtin/shrink.mbtx"` and `args: ["--", <focus>]`, where the focus is the Focus text below; when it is empty, pass no args. If the repository's AGENTS.md names the targets its checks build (such as native and js), put `--check-target <target>` for each before `--`, and `--check-in <dir>` for each separate workspace it names that imports this one (a directory with its own moon.work).
  #|2. Wait for the job with `job_wait` and read it with `job_output`. If the run stops before starting (not at the repository root, uncommitted changes, HEAD not on the default branch, gh not signed in), report why and stop: do not commit, stash or push anything to get past it.
  #|3. Report the stacked pull requests it opened, in order, with what each round removed from the interface and kept in exports.mbt; the changes the reviewers rejected; and the packages it gave up on. If it printed a "continue from" line, show it, and do not run it yourself.
  #|
  #|Focus:

///|
/// What `/dream [focus]` sends. It ends on `Focus:`, which the text typed
/// after the command completes.
const DreamPrompt : String =
  // language = markdown
  #|Consolidate recent OpenSeek sessions into durable project memory and reusable skills with the bundled dream workflow.
  #|
  #|1. Call the `mbtx` tool with `filename: "@builtin/dream.mbtx"` and `args: ["--", <focus>]`, where the focus is the Focus text below; when it is empty, pass no args.
  #|2. Wait for the job with `job_wait` and read it with `job_output`.
  #|3. Report what was added, updated, or pruned in `.openseek/memory/` (MEMORY.md, topics/, and skills/), or say plainly if everything was already up to date.
  #|
  #|Focus:

///|
fn Model::openseek_commands(
  self : Model,
  editing_queue~ : Bool,
) -> Array[@composer.SlashCommand] {
  let commands : Array[@composer.SlashCommand] = [
    {
      label: "/compact",
      detail: shell_text(self.locale, CompactContext),
      command: "compact",
      prompt: None,
    },
    {
      label: "/goal",
      detail: shell_text(self.locale, SetGoal),
      command: "goal",
      prompt: None,
    },
    {
      label: "/view",
      detail: shell_text(self.locale, ToggleTranscriptView),
      command: "view",
      prompt: None,
    },
    {
      label: "/ultrareview",
      detail: shell_text(self.locale, UltraReview),
      command: "ultrareview",
      prompt: Some(UltrareviewPrompt),
    },
    {
      label: "/simplify",
      detail: shell_text(self.locale, SimplifyProject),
      command: "simplify",
      prompt: Some(SimplifyPrompt),
    },
    {
      label: "/shrink",
      detail: shell_text(self.locale, ShrinkApi),
      command: "shrink",
      prompt: Some(ShrinkPrompt),
    },
    {
      label: "/dream",
      detail: shell_text(self.locale, DreamConsolidate),
      command: "dream",
      prompt: Some(DreamPrompt),
    },
  ]
  if !editing_queue {
    commands.push({
      label: "/feedback",
      detail: shell_text(self.locale, SubmitFeedback),
      command: "feedback",
      prompt: None,
    })
  }
  commands
}
