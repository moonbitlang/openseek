///|
#derive(Eq)
priv struct ToolbarPage {
  account_epoch : Int32
  library : String
  detail : String?
  title : String
  dismiss : String
  list : Toolbar?
}

///|
impl ToJson for ToolbarTab with fn to_json(tab) {
  {
    "id": tab.id,
    "label": tab.label,
    "count": tab.count.map_or(Json::null(), ToJson::to_json),
    "selected": tab.selected,
  }
}

///|
impl ToJson for Toolbar with fn to_json(list) {
  { "tabs": list.tabs, "refresh": list.refresh, "canRefresh": list.can_refresh }
}

///|
priv struct ToolbarSnapshot {
  token : String
  page : ToolbarPage
}

///|
impl ToJson for ToolbarSnapshot with fn to_json(snapshot) {
  let page = snapshot.page
  {
    "token": snapshot.token,
    "title": page.title,
    "dismiss": page.dismiss,
    "list": page.list.map_or(Json::null(), ToJson::to_json),
  }
}

///|
fn ToolbarPage::command(
  self : ToolbarPage,
  id : String,
  emit : @cmd.Emit[Msg],
  close : @cmd.Cmd,
) -> @cmd.Cmd? {
  match (self.list, id) {
    (None, "back") => Some(emit(BackToList))
    (Some(_), "close") => Some(close)
    (Some(list), "refresh") if list.can_refresh => Some(emit(RefreshCatalog))
    (Some(list), _) => {
      for tab in list.tabs {
        if id == tab.id {
          return Some(emit(Browse(tab.section)))
        }
      }
      None
    }
    _ => None
  }
}

///|
extern "js" fn new_toolbar_token() -> String =
  #|() => crypto.randomUUID()

///|
extern "js" fn listen_toolbar(perform : (String, String) -> Bool) -> () -> Unit =
  #|perform => {
  #|  window.consoleSkillsV1 = {perform};
  #|  return () => { delete window.consoleSkillsV1; };
  #|}

///|
priv suberror NativeSkillsToolbar {
  NativeSkillsToolbar(ToolbarPage)
}

///|
/// While the dialog is presented, the host renders its toolbar and returns
/// semantic actions to this instance of the Skills component.
pub fn State::native_toolbar_subscription(
  self : State,
  input : Input,
  account_epoch~ : Int32,
  title~ : String,
  dismiss~ : String,
  emit : @cmd.Emit[Msg],
  close~ : @cmd.Cmd,
  publish~ : (String) -> Unit,
) -> @sub.Sub {
  let detail = if input.available() {
    self.detail_target(input.library).map(preview_cache_key)
  } else {
    None
  }
  let page : ToolbarPage = {
    account_epoch,
    library: input.library.key(),
    detail,
    title: if detail is Some(_) {
      detail_title(input.locale)
    } else {
      title
    },
    dismiss,
    list: if detail is None {
      Some(self.toolbar(input, input.locale))
    } else {
      None
    },
  }
  @crash_page.until_crash("native-skills-toolbar", NativeSkillsToolbar(page), (
    payload,
    scheduler,
  ) => {
    guard payload is NativeSkillsToolbar(initial) else { return None }
    let mut current = initial
    let mut token = Some(new_toolbar_token())
    let stop = listen_toolbar((received, id) => {
      guard token == Some(received) &&
        current.command(id, emit, close) is Some(command) else {
        return false
      }
      scheduler.add(command)
      true
    })
    fn send() {
      if token is Some(value) {
        let snapshot : ToolbarSnapshot = { token: value, page: current, }
        publish(ToJson::to_json(snapshot).stringify())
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
        if payload is NativeSkillsToolbar(next) && next != current {
          if next.account_epoch != current.account_epoch ||
            next.library != current.library ||
            next.detail != current.detail {
            token = Some(new_toolbar_token())
          }
          current = next
          send()
        }
      },
    })
  })
}
