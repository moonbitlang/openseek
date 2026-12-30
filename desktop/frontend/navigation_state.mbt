///|
priv enum NavigationMsg {
  Browser(@navigation_browser.Snapshot)
  Link(@url.UrlRequest)
  CloudHome
  Retry
  SessionReady(@interop.ConversationKey, revision~ : Int32)
}

///|
#derive(Eq)
priv enum NavigationPhase {
  Waiting
  Active
  Missing
  PreparingNew
  Invalid
  Failed(String)
}

///|
#derive(Eq)
priv enum SshOpenTarget {
  Project(@common.Uri?)
  Session(String, @common.Uri?)
  Archived(String, @common.Uri)
  PickProject
}

///|
/// Offline SSH navigation intent owned by the navigation layer. SSH only sees
/// a declarative `ConnectionRequest?` while `connect_active` is `true`, and
/// never inspects project/session destinations or navigation generations.
#derive(Eq)
priv struct SshPendingOpen {
  request_id : Int32
  host : String
  target : SshOpenTarget
  generation : Int32
  connect_active : Bool
}

///|
#derive(Eq)
priv struct AppNavigation {
  location : @routes.Location?
  phase : NavigationPhase
  browser_ready : Bool
  sessions : Result[Unit, String]?
  archived : Result[Unit, String]?
  new_chat_requested : Bool
  revision : Int32
  pending_ssh_open : SshPendingOpen?
  next_ssh_request_id : Int32
}

///|
fn AppNavigation::empty() -> AppNavigation {
  {
    location: None,
    phase: Active,
    browser_ready: false,
    sessions: None,
    archived: None,
    new_chat_requested: false,
    revision: 0,
    pending_ssh_open: None,
    next_ssh_request_id: 0,
  }
}

///|
fn Model::request_new_navigation(self : Model) -> Model {
  {
    ..self,
    navigation: {
      ..self.navigation,
      revision: self.navigation.revision + 1,
      new_chat_requested: true,
    },
  }
}
