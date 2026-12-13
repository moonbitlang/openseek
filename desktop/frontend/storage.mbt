// Page-local UI preferences persisted in the webview's localStorage. Access
// is guarded — a webview profile may deny storage — and a denied store just
// means the defaults come back next launch.
// Appearance preferences deliberately keep defaults on read failures and keep
// in-memory changes on write failures. The shared storage binding retains errors.
// Language uses language.mbt's explicit Result/optional read and reports failures.
//
// The engine endpoint settings (provider, URLs, API keys) are NOT here: they
// live on the host (`settings.get`/`set`), because relay pages
// for different devices share one browser origin — a secret in
// localStorage would leak across hosts.

///|
fn load_saved_settings(
  is_desktop~ : Bool,
  dispatch : @cmd.Emit[Msg],
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    scheduler.add(load_language(is_desktop~, dispatch))
    scheduler.add(
      dispatch(
        SettingsLoaded(
          notification_corner=load_setting(NotificationCornerStorageKey),
          tree_layout=load_setting(TreeLayoutStorageKey),
          theme=load_setting(ThemeStorageKey),
          font_size=load_setting(AppFontSizeStorageKey),
          minimal_transcript=load_setting(MinimalTranscriptStorageKey) !=
            Some("false"),
          fps_overlay_enabled=load_setting(FpsOverlayStorageKey) == Some("true"),
          model=load_setting(ModelStorageKey),
          conversation_approvals=load_setting(ConversationApprovalsStorageKey),
          agent=load_setting(AgentStorageKey),
          openseek_effort=load_setting(OpenSeekReasoningStorageKey),
          glm_effort=load_setting(GlmReasoningStorageKey),
          openai_oauth_effort=load_setting(OpenAIOAuthReasoningStorageKey),
        ),
      ),
    )
    if load_setting(WorkSidebarLayoutStorageKey).bind(WorkSidebarLayout::parse)
      is Some(layout) {
      scheduler.add(dispatch(WorkSidebarLayoutLoaded(layout)))
    }
    if load_setting(SidebarModeStorageKey).bind(parse_sidebar_mode)
      is Some(mode) {
      scheduler.add(dispatch(SidebarModeLoaded(mode)))
    }
    if load_setting(PinnedConversationsStorageKey) is Some(stored) {
      scheduler.add(
        dispatch(PinnedConversationsLoaded(parse_pinned_conversations(stored))),
      )
    }
    scheduler.add(
      dispatch(
        CloudFollowupLoaded(load_setting(CloudFollowupBehaviorStorageKey)),
      ),
    )
    if load_setting(OverviewStorageKey) is Some(stored) {
      scheduler.add(dispatch(OverviewLoaded(stored == "true")))
    }
    if load_setting(FoldedProjectsStorageKey) is Some(stored) {
      scheduler.add(
        dispatch(
          FoldedProjectsLoaded(
            parse_string_list(stored, limit=FoldedProjectsLimit),
          ),
        ),
      )
    }
    scheduler.add(
      dispatch(
        MoonBit365PrivacyNoticeLoaded(
          load_setting(MoonBit365PrivacyNoticeDismissedStorageKey) ==
          Some("true"),
        ),
      ),
    )
  })
}

///|
fn sidebar_mode_wire(mode : @sidebar.Mode) -> String {
  match mode {
    ChatMode => "chat"
    WorkMode => "work"
  }
}

///|
fn parse_sidebar_mode(text : String) -> @sidebar.Mode? {
  match text {
    "chat" => Some(ChatMode)
    "work" => Some(WorkMode)
    _ => None
  }
}

///|
fn save_work_sidebar_layout(layout : WorkSidebarLayout) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => save_setting(WorkSidebarLayoutStorageKey, layout.wire()))
}

///|
fn save_sidebar_mode(mode : @sidebar.Mode) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    save_setting(SidebarModeStorageKey, sidebar_mode_wire(mode))
  })
}

///|
fn save_cloud_followup_behavior(behavior : FollowupBehavior) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    save_setting(CloudFollowupBehaviorStorageKey, behavior.wire())
  })
}

///|
fn save_notification_corner(corner : NotificationCorner) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => save_setting(NotificationCornerStorageKey, corner.wire()))
}

///|
fn save_tree_layout(layout : @fileeditor.TreeLayout) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => save_setting(TreeLayoutStorageKey, layout.wire()))
}

///|
fn save_fps_overlay(enabled : Bool) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => save_setting(FpsOverlayStorageKey, enabled.to_string()))
}

///|
/// Persist the tier new conversations start from.
fn save_default_model(model : @deepseek.Model) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => save_setting(ModelStorageKey, model.to_string()))
}

///|
/// Persist the agent new conversations start with.
fn save_default_agent(agent : AgentChoice) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => save_setting(AgentStorageKey, agent.wire()))
}

///|
/// Persist OpenSeek's typed reasoning choice for its next engine operation.
fn @protocol.Thinking::save(self : @protocol.Thinking) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => save_setting(OpenSeekReasoningStorageKey, self.wire()))
}

///|
/// Persist GLM's reasoning choice independently from DeepSeek's. In
/// particular, a stored DeepSeek Max must not turn a fresh GLM chat into a
/// long forced-thinking run.
fn @protocol.Thinking::save_for_glm(self : @protocol.Thinking) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => save_setting(GlmReasoningStorageKey, self.wire()))
}

///|
/// Persist the user's preferred OpenAI OAuth reasoning effort independently
/// from DeepSeek and GLM.
fn save_openai_oauth_reasoning(effort : String) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => save_setting(OpenAIOAuthReasoningStorageKey, effort))
}

///|
/// Persist one conversation's approval choice, merging into the rows already
/// stored rather than writing this page's whole list over them. Relay
/// console pages share one browser origin, so a second tab holds a copy
/// loaded at its own startup; dumping that stale copy would delete whatever
/// the other tab has since chosen for unrelated conversations — a scalar
/// preference next to this one only races over its own value, but a
/// collection loses rows.
///
/// This preserves those rows; it does not make tabs live-consistent. A tab
/// still learns another's choices only when it reloads, which is the same
/// staleness every other preference here already has.
fn save_conversation_approval(
  key : String,
  approval : @protocol.OpenSeekApproval,
) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    let stored = load_setting(ConversationApprovalsStorageKey)
      .map(parse_conversation_approvals)
      .unwrap_or([])
    let rows = approvals_with(stored, key, approval)
    save_setting(ConversationApprovalsStorageKey, Json(rows).stringify())
  })
}

///|
/// Legacy string rows represent Ask. New rows store the mode explicitly.
fn parse_conversation_approvals(
  text : String,
) -> Array[(String, @protocol.OpenSeekApproval)] {
  let choices : Array[(String, @protocol.OpenSeekApproval)] = []
  guard (@json.parse(text) catch { _ => return [] }) is Array(rows) else {
    return []
  }
  for row in rows {
    guard choices.length() < ConversationApprovalsLimit else { break }
    let (key, mode) = match row {
      String(key) => (key, @protocol.ApprovalAsk)
      [String(key), String(value)] => {
        guard @protocol.OpenSeekApproval::parse(value) is Some(mode) else {
          continue
        }
        (key, mode)
      }
      _ => continue
    }
    if !key.is_empty() &&
      !(mode is ApprovalReview) &&
      !choices.any(row => row.0 == key) {
      choices.push((key, mode))
    }
  }
  choices
}

///|
/// Persist one conversation's pin state, merging into the stored list so a
/// second relay tab does not overwrite pins toggled elsewhere.
fn save_conversation_pin(key : String, pinned : Bool) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    let stored = load_setting(PinnedConversationsStorageKey)
      .map(parse_pinned_conversations)
      .unwrap_or([])
    let keys = pinned_conversations_with(stored, key, pinned)
    save_setting(PinnedConversationsStorageKey, Json(keys).stringify())
  })
}

///|
fn parse_pinned_conversations(text : String) -> Array[String] {
  let keys : Array[String] = []
  guard (@json.parse(text) catch { _ => return [] }) is Array(rows) else {
    return []
  }
  for row in rows {
    guard keys.length() < PinnedConversationsLimit else { break }
    guard row is String(key) && !key.is_empty() else { continue }
    if !keys.contains(key) {
      keys.push(key)
    }
  }
  keys
}

///|
/// Persist the Settings selection. An absent key still parses as the initial
/// System state, while an explicit System choice survives subsequent reloads.
fn Theme::save(self : Theme) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => save_setting(ThemeStorageKey, self.wire()))
}

///|
/// Persist the type scale used by every app-owned text surface.
fn AppFontSize::save(self : AppFontSize) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => save_setting(AppFontSizeStorageKey, self.wire()))
}

///|
fn load_setting(storage_key : String) -> String? {
  // Appearance preferences are best-effort; the UI keeps its defaults when
  // the browser denies storage. Durable drafts use a reporting policy instead.
  match @base_browser.local_storage_get(storage_key) {
    Ok(value) => value
    Err(_) => None
  }
}

///|
fn save_setting(storage_key : String, value : String) -> Unit {
  @base_browser.local_storage_set(storage_key, value) |> ignore
}

///|
/// Like the detailed-transcript preference, the overview's visibility is local
/// to this browser profile.
fn save_overview_open(open : Bool) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => save_setting(OverviewStorageKey, open.to_string()))
}

///|
/// Persist acknowledgement of the one-time MoonBit 365 provider privacy notice.
fn save_moonbit365_privacy_notice_dismissed() -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    save_setting(MoonBit365PrivacyNoticeDismissedStorageKey, "true")
  })
}

///|
/// The preference is local to this browser profile, like the other appearance
/// settings. Constructing this command does not read or write browser state.
fn save_minimal_transcript(enabled : Bool) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    save_setting(MinimalTranscriptStorageKey, enabled.to_string())
  })
}

///|
fn parse_string_list(text : String, limit~ : Int32) -> Array[String] {
  let items : Array[String] = []
  guard (@json.parse(text) catch { _ => return [] }) is Array(rows) else {
    return []
  }
  for row in rows {
    guard items.length() < limit else { break }
    guard row is String(key) && !key.is_empty() && !items.contains(key) else {
      continue
    }
    items.push(key)
  }
  items
}

///|
fn string_list_with(
  items : Array[String],
  key : String,
  present~ : Bool,
  limit~ : Int32,
) -> Array[String] {
  guard !key.is_empty() else { return items }
  guard limit > 0 else { return [] }
  let next : Array[String] = []
  if present {
    next.push(key)
  }
  for item in items {
    guard next.length() < limit else { break }
    if item != key && !next.contains(item) {
      next.push(item)
    }
  }
  next
}

///|
/// Persist one project's fold state, merging into the current stored list so
/// concurrent tabs sharing one browser origin do not overwrite unrelated rows.
fn save_project_fold(key : String, folded : Bool) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    let stored = load_setting(FoldedProjectsStorageKey)
      .map(text => parse_string_list(text, limit=FoldedProjectsLimit))
      .unwrap_or([])
    let rows = string_list_with(
      stored,
      key,
      present=folded,
      limit=FoldedProjectsLimit,
    )
    save_setting(FoldedProjectsStorageKey, Json(rows).stringify())
  })
}
