///|
#derive(Eq)
struct ToolbarPage {
  generation : Int32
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
pub(all) enum ToolbarAction {
  Close
  Apply(Msg)
}

///|
pub fn ToolbarPage::action(self : ToolbarPage, id : String) -> ToolbarAction? {
  match (self.list, id) {
    (None, "back") => Some(Apply(BackToList))
    (Some(_), "close") => Some(Close)
    (Some(list), "refresh") if list.can_refresh => Some(Apply(RefreshCatalog))
    (Some(list), _) => {
      for tab in list.tabs {
        if id == tab.id {
          return Some(Apply(Browse(tab.section)))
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
pub fn State::native_toolbar_page(
  self : State,
  input : Input,
  account_epoch~ : Int32,
  title~ : String,
  dismiss~ : String,
) -> ToolbarPage {
  let detail = if input.available() {
    self.detail_target(input.library).map(preview_cache_key)
  } else {
    None
  }
  {
    generation: self.toolbar_generation,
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
}

///|
pub fn ToolbarPage::same_presentation(
  self : ToolbarPage,
  other : ToolbarPage,
) -> Bool {
  self.generation == other.generation &&
  self.account_epoch == other.account_epoch &&
  self.library == other.library &&
  self.detail == other.detail
}

///|
pub fn ToolbarPage::subscription(
  self : ToolbarPage,
  perform : (ToolbarPage, String, (@mobile_shell.Outcome) -> Unit) -> @cmd.Cmd,
  publish : (Json) -> Unit,
) -> @sub.Sub {
  @crash_page.until_crash("native-skills-toolbar", NativeSkillsToolbar(self), (
    payload,
    scheduler,
  ) => {
    guard payload is NativeSkillsToolbar(initial) else { return None }
    let mut current = initial
    let mut token = Some(new_toolbar_token())
    fn invoke(
      control : @mobile_shell.Control,
      finish : (@mobile_shell.Outcome) -> Unit,
    ) -> Bool {
      let { token: received, id, } = control
      guard token == Some(received) && current.action(id) is Some(_) else {
        return false
      }
      scheduler.add(perform(current, id, finish))
      true
    }
    fn send() {
      if token is Some(value) {
        let snapshot : ToolbarSnapshot = { token: value, page: current, }
        publish(ToJson::to_json(snapshot))
      }
    }
    let stop = if @mobile_shell.owns(Skills) {
      @mobile_shell.skills.bind(invoke, on_visibility=visible => {
        token = if visible { Some(new_toolbar_token()) } else { None }
        if visible {
          send()
        } else {
          publish(Json::null())
        }
      })
    } else {
      send()
      listen_toolbar((token, action) => invoke({ token, id: action, }, _ => ()))
    }
    Some({
      unload: _ => {
        token = None
        stop()
        publish(Json::null())
      },
      update_tagger: payload => {
        if payload is NativeSkillsToolbar(next) && next != current {
          if token is Some(_) && !next.same_presentation(current) {
            token = Some(new_toolbar_token())
          }
          current = next
          send()
        }
      },
    })
  })
}
