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
  publish : (Json) -> Unit
  mut action : JumpAction?
  mut label : String?
  mut exposed : Bool
  mut mounted : Bool
}

///|
fn NativeJump::present(self : NativeJump, label : String?) -> Unit {
  guard self.mounted else { return }
  self.label = label
  let label = if self.exposed { label } else { None }
  if self.action.map(action => action.label) != label {
    self.action = label.map(label => { token: @uuid.mint(), label, })
    (self.publish)(self.action.map_or(Json::null(), ToJson::to_json))
  }
}

///|
priv suberror NativeTranscriptJump {
  NativeTranscriptJump
}

///|
fn NativeJump::subscription(
  self : NativeJump,
  emit : @cmd.Emit[Msg],
) -> @sub.Sub {
  @crash_page.until_crash("native-transcript-jump", NativeTranscriptJump, (
    _,
    scheduler,
  ) => {
    let mut accepted : String? = None
    fn invoke(
      token : String,
      finish : (@mobile_shell.Outcome) -> Unit,
    ) -> Bool {
      guard self.action is Some(action) &&
        action.token == token &&
        accepted != Some(token) else {
        return false
      }
      accepted = Some(token)
      scheduler.add(emit(NativeJumpToLatest(self, token, finish)))
      true
    }
    let stop = @mobile_shell.transcript.bind(invoke, on_visibility=visible => {
      self.exposed = visible
      self.present(self.label)
    })
    if self.action is None {
      (self.publish)(Json::null())
    }
    Some({
      unload: _ => {
        stop()
        self.present(None)
        self.mounted = false
      },
      update_tagger: _ => (),
    })
  })
}
