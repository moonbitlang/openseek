///|
/// The page selected by the renderer. A recoverable chat error keeps the chat
/// layout, while a missing route hands its localized reason to the host.
priv enum ConsolePage {
  Checking
  Loading
  Ready
  SignIn
  Chat
  ChatError
  Unavailable(String)
}

///|
#derive(Eq)
priv enum NativePageState {
  Loading(inline~ : Bool)
  Ready
  SignIn
  Chat
  Unavailable(String)
}

///|
#derive(Eq)
priv struct NativePageSnapshot {
  href : String
  state : NativePageState
}

///|
impl ToJson for NativePageSnapshot with fn to_json(self) {
  match self.state {
    Loading(inline~) =>
      { "href": self.href, "state": "loading", "inline": inline }
    SignIn => { "href": self.href, "state": "signIn" }
    Chat => { "href": self.href, "state": "chat" }
    Ready => { "href": self.href, "state": "ready" }
    Unavailable(reason) =>
      { "href": self.href, "state": "unavailable", "reason": reason }
  }
}

///|
extern "js" fn console_page_href() -> String =
  #|() => location.href

///|
extern "js" fn after_page_paint(done : () -> Unit) -> Unit =
  #|done => requestAnimationFrame(() => requestAnimationFrame(done))

///|
#derive(Eq)
priv enum CompactChatLayout {
  NoChat
  Chat(editor~ : Bool)
}

///|
priv struct NativePageLifecycle {
  publish : (String) -> Unit
  mut rendered : (NativePageSnapshot, CompactChatLayout)?
  mut sent : NativePageSnapshot?
  mut painted : CompactChatLayout
  mut crashed : Bool
}

///|
fn NativePageLifecycle::new(publish : (String) -> Unit) -> Self {
  { publish, rendered: None, sent: None, painted: NoChat, crashed: false, }
}

///|
fn NativePageLifecycle::report(
  self : Self,
  state : NativePageState,
  layout : CompactChatLayout,
) -> Unit {
  let next = { href: console_page_href(), state, }
  let rendered = (next, layout)
  if self.rendered == Some(rendered) {
    return
  }
  self.rendered = Some(rendered)
  let send = () => {
    if self.sent != Some(next) {
      self.sent = Some(next)
      (self.publish)(ToJson::to_json(next).stringify())
    }
  }
  if state is Loading(..) {
    send()
  } else {
    // The render that chose this page still has to reach the screen. A later
    // render or a history change can supersede it before that paint.
    after_page_paint(() => {
      if self.rendered is Some(current) &&
        physical_equal(current, rendered) &&
        console_page_href() == next.href {
        self.painted = layout
        send()
      }
    })
  }
}

///|
fn NativePageLifecycle::show_crash(self : Self) -> Unit {
  self.crashed = true
  self.report(Ready, NoChat)
}

///|
fn NativePageLifecycle::present(
  self : Self,
  page : ConsolePage,
  sidebar~ : Bool,
  compact~ : Bool,
  editor~ : Bool,
) -> (Bool, String?) {
  guard !self.crashed else { return (false, None) }
  let inline = page is Loading && self.painted is Chat(..) && sidebar
  let chat = compact && (inline || page is (Chat | ChatError))
  let (state, layout) = match page {
    Checking | Loading => {
      let layout = if !inline {
        "loading"
      } else if self.painted is Chat(editor=true) {
        "inline-editor"
      } else {
        "inline"
      }
      (NativePageState::Loading(inline~), Some(layout))
    }
    Unavailable(reason) => (Unavailable(reason), Some("unavailable"))
    Ready | ChatError => (Ready, None)
    SignIn => (SignIn, None)
    Chat => (Chat, None)
  }
  self.report(state, if chat { Chat(editor~) } else { NoChat })
  (chat, layout)
}
