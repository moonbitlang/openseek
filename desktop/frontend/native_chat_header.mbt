///|
#derive(Eq)
priv struct NativeChatHeader {
  account_epoch : Int32
  navigation_generation : Int32
  slot : TranscriptSlot
  selection : ChatSelection?
  locale : @i18n.Locale
  actions : Array[ChatHeaderAction]
}

///|
fn Model::native_chat_header(self : Model) -> NativeChatHeader? {
  guard self.screen is Chat &&
    self.navigation.phase is Active &&
    self.native_sidebar_account() is Some(_) &&
    (self.cloud_selected() || !self.is_console_gated()) &&
    !self.file_panel_visible() &&
    !(self.terminal_panel_visible() && self.terminal_panel.maximized) &&
    !(self.narrow && self.sidebar.drawer_open) &&
    !self.sidebar_tool_dialog_open() &&
    !(self.github_import is Some({ native_open: true, .. })) &&
    self.native_toolbar_uncovered() else {
    return None
  }
  let column = self.chat_column()
  guard column is (Transcript(slot~, ..) | CloudTranscript(slot~)) else {
    return None
  }
  let actions = [self.chat_panel_toggle(), ..self.chat_header_actions(column)]
  Some({
    account_epoch: self.account_epoch,
    navigation_generation: self.chat_navigation_generation,
    slot,
    selection: self.selected_conversation,
    locale: self.locale,
    actions: actions.filter(action => action.available()),
  })
}

///|
priv struct ChatHeaderMenu {
  token : String
  header : NativeChatHeader
}

///|
impl ToJson for ChatHeaderMenu with fn to_json(menu) {
  let actions : Array[Json] = menu.header.actions.map(action => {
    "id": action.id(),
    "title": action.native_title(menu.header.locale),
  })
  { "token": menu.token, "actions": actions }
}

///|
priv suberror NativeChatHeaderSub {
  NativeChatHeaderSub(NativeChatHeader)
}

///|
fn NativeChatHeader::subscription(
  self : NativeChatHeader,
  emit : @cmd.Emit[Msg],
  publish : (Json) -> Unit,
) -> @sub.Sub {
  @crash_page.until_crash("native-chat-header", NativeChatHeaderSub(self), (
    payload,
    scheduler,
  ) => {
    guard payload is NativeChatHeaderSub(initial) else { return None }
    let mut current = initial
    let mut token : String? = None
    fn perform(
      control : @mobile_shell.Control,
      finish : (@mobile_shell.Outcome) -> Unit,
    ) -> Bool {
      let { token: received, id, .. } = control
      guard token == Some(received) else { return false }
      for action in current.actions {
        if action.id() == id {
          let owner = current
          scheduler.add(
            emit(
              MobileAction(
                model => {
                  token == Some(received) &&
                  @mobile_shell.allows(ChatHeader) &&
                  model.native_chat_header() == Some(owner)
                },
                InvokeChatHeader(owner, action),
                finish,
              ),
            ),
          )
          return true
        }
      }
      false
    }
    fn send() {
      if token is Some(value) {
        let menu : ChatHeaderMenu = { token: value, header: current, }
        publish(ToJson::to_json(menu))
      }
    }
    let stop = @mobile_shell.chat_header.bind(perform, on_visibility=visible => {
      token = if visible { Some(@repo_uuid.mint()) } else { None }
      if visible {
        send()
      } else {
        publish(Json::null())
      }
    })
    Some({
      unload: _ => {
        token = None
        stop()
        if pending_presentation_paint.val {
          deferred_surface_refreshes.push(() => publish(Json::null()))
        } else {
          publish(Json::null())
        }
      },
      update_tagger: payload => {
        if payload is NativeChatHeaderSub(next) && next != current {
          current = next
          if token is Some(_) {
            token = Some(@repo_uuid.mint())
          }
          send()
        }
      },
    })
  })
}
