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
    !(self.terminal_panel_visible() && self.terminal.is_maximized()) &&
    !(self.narrow && self.sidebar.drawer_open) &&
    !self.sidebar_tool_dialog_open() &&
    self.github_import is None &&
    self.native_toolbar_uncovered() else {
    return None
  }
  let column = self.chat_column()
  guard column is (Transcript(slot~, ..) | CloudTranscript(slot~)) else {
    return None
  }
  let actions = self.chat_header_actions(column)
  actions.push(self.chat_panel_toggle())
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
    "title": action.title(menu.header.locale),
  })
  { "token": menu.token, "actions": actions }
}

///|
extern "js" fn listen_chat_header(
  perform : (String, String) -> Bool,
) -> () -> Unit =
  #|perform => {
  #|  window.consoleChatHeaderV1 = {perform(token, id) {
  #|    // Browser-owned dialogs can open before UIKit receives a layout update.
  #|    if (Array.from(document.getElementsByTagName('dialog')).some(dialog => dialog.open)) return false;
  #|    return perform(token, id);
  #|  }};
  #|  return () => { delete window.consoleChatHeaderV1; };
  #|}

///|
priv suberror NativeChatHeaderSub {
  NativeChatHeaderSub(NativeChatHeader)
}

///|
fn NativeChatHeader::subscription(
  self : NativeChatHeader,
  emit : @cmd.Emit[Msg],
  publish : (String) -> Unit,
) -> @sub.Sub {
  @crash_page.until_crash("native-chat-header", NativeChatHeaderSub(self), (
    payload,
    scheduler,
  ) => {
    guard payload is NativeChatHeaderSub(initial) else { return None }
    let mut current = initial
    let mut token = Some(@repo_uuid.mint())
    let stop = listen_chat_header((received, id) => {
      guard token == Some(received) else { return false }
      for action in current.actions {
        if action.id() == id {
          scheduler.add(emit(InvokeChatHeader(current, action)))
          return true
        }
      }
      false
    })
    fn send() {
      if token is Some(value) {
        let menu : ChatHeaderMenu = { token: value, header: current, }
        publish(ToJson::to_json(menu).stringify())
      }
    }
    send()
    Some({
      unload: _ => {
        token = None
        stop()
        publish("null")
      },
      update_tagger: payload => {
        if payload is NativeChatHeaderSub(next) && next != current {
          current = next
          token = Some(@repo_uuid.mint())
          send()
        }
      },
    })
  })
}
