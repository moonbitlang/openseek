///|
/// Every load state uses the same catalog label as the sidebar. Only an
/// unlisted conversation needs a temporary label from its local state. Fresh
/// chats keep the same default title before typing and until the first send.
fn Model::selected_conversation_title(self : Model) -> String {
  if self.cloud_draft_identity() is Some(_) {
    return shell_text(self.locale, NewChatLabel)
  }
  if self.cloud_selected() {
    return self.cloud_title()
  }
  guard self.conversation_selection() is Some(selected) else {
    return "MoonBit 365"
  }
  if self.device_state(selected.channel) is Some(device) {
    let items = match selected.record {
      LiveRecord => device.sessions
      ArchivedRecord => device.archived
    }
    for item in items {
      if item.id == selected.session && item.workspace == selected.workspace {
        return session_item_label(item)
      }
    }
  }
  if self.find_conversation(selected.channel, selected.session) is Some(conv) &&
    conv.store() == selected.workspace &&
    conv.record == selected.record {
    return if self.conversation_is_new_chat(conv) {
      shell_text(self.locale, NewChatLabel)
    } else {
      unlisted_conversation_label(locale=self.locale, conv)
    }
  }
  selected.session
}

///|
/// Work conversations show their project before the title. Managed Chats
/// omit the storage workspace; classification follows the conversation,
/// independent of which sidebar list the user is browsing.
fn Model::conversation_heading(
  self : Model,
  channel : @interop.ChannelId,
  tooltip : String,
  workspace : @common.Uri?,
) -> Array[@html.Html] {
  let items : Array[@html.Html] = []
  if workspace is Some(workspace) &&
    !self
    .device_state(channel)
    .map_or(false, dev => {
      dev.is_chat_workspace(workspace) || dev.is_independent_store(workspace)
    }) {
    items.push(
      @html.span(class="topbar-workspace", title=workspace.path, [
        icon(icon_folder),
        @html.span(class="topbar-workspace-label", @resource.label(workspace)),
        @html.span(
          class="topbar-workspace-separator",
          attrs=@html.Attrs::build().aria_hidden("true"),
          "/",
        ),
      ]),
    )
  }
  items.push(
    @html.h1(
      class="topbar-title",
      title=tooltip,
      self.selected_conversation_title(),
    ),
  )
  items
}

///|
/// The web toolbar and the native conversation menu dispatch the same actions.
#derive(Eq)
priv enum ChatHeaderAction {
  HostExport((@interop.ChannelId, @protocol.SessionExportPayload)?)
  CloudExport
  Terminal(open~ : Bool, enabled~ : Bool, workspace~ : Bool)
  Overview(open~ : Bool)
  Panel(open~ : Bool, visible~ : Bool, enabled~ : Bool)
}

///|
fn Model::supports_terminal(self : Model) -> Bool {
  !self.mobile && !native_mobile_shell()
}

///|
fn Model::host_terminal_header_action(self : Model) -> ChatHeaderAction {
  let target = terminal_target(self)
  Terminal(
    open=self.terminal_panel.open,
    enabled=target.has_workspace(),
    workspace=!target.needs_workspace_directory(),
  )
}

///|
fn Model::chat_header_actions(
  self : Model,
  column : ChatColumn,
) -> Array[ChatHeaderAction] {
  let actions = []
  let show_terminal = self.supports_terminal() && !self.narrow
  if self.cloud_selected() {
    let saved = self.cloud_identity() is Some(_)
    if saved {
      actions.push(CloudExport)
    }
    if show_terminal &&
      self.cloud.allow_shell != Some(false) &&
      self.account is Some(_) &&
      !self.cloud_archived() &&
      (saved || self.cloud_draft_identity() is Some(_)) {
      actions.push(
        Terminal(open=self.terminal_panel.open, enabled=true, workspace=true),
      )
    }
    if saved {
      actions.push(Overview(open=self.overview_open))
    }
  } else if !self.is_console_gated() {
    if self.session_tray_editable() {
      if column is Transcript(..) && show_terminal {
        actions.push(self.host_terminal_header_action())
      }
    } else {
      let source = match column {
        Transcript(conversation=conv, ..) if self.screen is Chat &&
          !conv.messages.is_empty() =>
          Some(
            (
              conv.device,
              conv.export_source(self.selected_conversation_title()),
            ),
          )
        _ => None
      }
      actions.push(HostExport(source))
      if column is Transcript(..) {
        if show_terminal {
          actions.push(self.host_terminal_header_action())
        }
        actions.push(Overview(open=self.overview_open))
      }
    }
  }
  actions
}

///|
fn Model::chat_panel_toggle(self : Model) -> ChatHeaderAction {
  let open = self.file_panel_visible()
  let cloud = self.cloud_selected()
  let enabled = !cloud || file_ctx(self).cloud_files is Some(_)
  let visible = if cloud {
    enabled
  } else {
    open || self.active_conversation() is Some(_)
  }
  Panel(open~, visible~, enabled~)
}

///|
fn ChatHeaderAction::available(self : ChatHeaderAction) -> Bool {
  match self {
    HostExport(None) => false
    Terminal(open~, enabled~, ..) => open || enabled
    Panel(visible~, enabled~, ..) => visible && enabled
    _ => true
  }
}

///|
fn ChatHeaderAction::id(self : ChatHeaderAction) -> String {
  match self {
    HostExport(_) | CloudExport => "export"
    Terminal(..) => "terminal"
    Overview(..) => "overview"
    Panel(..) => "panel"
  }
}

///|
fn ChatHeaderAction::title(
  self : ChatHeaderAction,
  locale : @i18n.Locale,
) -> String {
  match self {
    HostExport(_) | CloudExport => shell_text(locale, ExportConversation)
    Terminal(open~, enabled~, workspace~) =>
      if open || enabled {
        @terminal.toggle_title(locale, open~)
      } else if !workspace {
        @terminal.no_workspace_title(locale)
      } else {
        @terminal.toggle_title(locale, open=false)
      }
    Overview(open~) => @conversation_overview.toggle_label(locale, open)
    Panel(open~, ..) =>
      shell_text(locale, if open { HidePanel } else { ShowPanel })
  }
}

///|
fn ChatHeaderAction::message(self : ChatHeaderAction) -> Msg? {
  match self {
    HostExport(Some((channel, source))) => Some(OpenExport(channel, source))
    HostExport(None) => None
    CloudExport => Some(OpenCloudExport)
    Terminal(open~, enabled~, ..) =>
      if open || enabled {
        Some(ToggleTerminal)
      } else {
        None
      }
    Overview(..) => Some(ToggleOverview)
    Panel(..) => Some(ToggleRightPanel)
  }
}

///|
fn ChatHeaderAction::button(
  self : ChatHeaderAction,
  locale : @i18n.Locale,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  let command = self.message().map_or(@cmd.none, msg => emit(msg))
  let title = self.title(locale)
  match self {
    HostExport(_) | CloudExport =>
      @html.button(
        class="panel-toggle",
        title~,
        attrs=@html.Attrs::build().aria_label(title),
        disabled=!self.available(),
        on_click=command,
        icon(icon_chat_export),
      )
    Terminal(open~, ..) =>
      @html.button(
        class=if open {
          "panel-toggle terminal-toggle active"
        } else {
          "panel-toggle terminal-toggle"
        },
        title~,
        attrs=@html.Attrs::build().aria_label(title),
        disabled=!self.available(),
        on_click=command,
        icon(icon_terminal),
      )
    Overview(open~) => @conversation_overview.toggle(locale~, open, command)
    Panel(open~, visible~, enabled~) =>
      @html.button(
        class=if visible {
          "panel-toggle right-panel-toggle"
        } else {
          "panel-toggle right-panel-toggle hidden"
        },
        title~,
        attrs=@html.Attrs::build()
          .aria_label(title)
          .aria_expanded(open.to_string())
          .disabled(!enabled),
        on_click=command,
        icon(icon_layout_sidebar_right),
      )
  }
}
