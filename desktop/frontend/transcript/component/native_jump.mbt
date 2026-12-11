///|
priv struct JumpAction {
  token : String
  label : String
}

///|
impl ToJson for JumpAction with fn to_json(action) {
  { "token": action.token, "label": action.label }
}

///|
/// One binding per mounted transcript. Pinning or leaving the conversation
/// retires the action that was displayed to the reader.
priv struct NativeJump {
  publish : (String) -> Unit
  mut action : JumpAction?
  mut mounted : Bool
}

///|
fn NativeJump::present(self : NativeJump, label : String?) -> String? {
  guard self.mounted else { return None }
  if self.action.map(action => action.label) != label {
    self.action = label.map(label => { token: @uuid.mint(), label, })
    (self.publish)(
      self.action.map_or(Json::null(), ToJson::to_json).stringify(),
    )
  }
  self.action.map(action => action.token)
}

///|
extern "js" fn listen_native_jump(jump : (String) -> Bool) -> () -> Unit =
  #|jump => {
  #|  const api = {jumpToLatest(token) {
  #|    if (document.querySelector('dialog[open], [popover]:popover-open')) return false;
  #|    return jump(token);
  #|  }};
  #|  window.consoleTranscriptV1 = api;
  #|  return () => { if (window.consoleTranscriptV1 === api) delete window.consoleTranscriptV1; };
  #|}

///|
priv suberror NativeTranscriptJump {
  NativeTranscriptJump
}

///|
fn NativeJump::subscription(self : NativeJump, jump : @cmd.Cmd) -> @sub.Sub {
  @crash_page.until_crash("native-transcript-jump", NativeTranscriptJump, (
    _,
    scheduler,
  ) => {
    let mut accepted : String? = None
    let stop = listen_native_jump(token => {
      guard self.action is Some(action) &&
        action.token == token &&
        accepted != Some(token) else {
        return false
      }
      accepted = Some(token)
      scheduler.add(jump)
      true
    })
    if self.action is None {
      (self.publish)("null")
    }
    Some({
      unload: _ => {
        stop()
        ignore(self.present(None))
        self.mounted = false
      },
      update_tagger: _ => (),
    })
  })
}
