///|
priv struct Binding {
  on_visibility : ((Bool) -> Unit)?
  perform : (Command, (Outcome) -> Unit) -> Bool
}

///|
priv struct Session {
  id : String
  capabilities : Array[Domain]
  send : (Json) -> Unit
  bindings : Map[Domain, Binding]
  snapshots : Map[Domain, Json]
  pending : Map[String, Command]
  mut retired : Bool
}

///|
let session : Ref[Session?] = Ref(None)

///|
fn Session::new(
  id : String,
  capabilities : Array[Domain],
  send : (Json) -> Unit,
) -> Session {
  {
    id,
    capabilities,
    send,
    bindings: {},
    snapshots: {},
    pending: {},
    retired: false,
  }
}

///|
pub fn owns(domain : Domain) -> Bool {
  session.val is Some(current) && current.capabilities.contains(domain)
}

///|
pub fn state(domain : Domain, data : Json) -> Unit {
  let data = presentation_data(domain, data)
  if session.val is Some(current) &&
    !current.retired &&
    current.capabilities.contains(domain) &&
    current.snapshots.get(domain) != Some(data) {
    current.snapshots[domain] = data
    (current.send)(message(current.id, "state", domain, data))
  }
}

///|
pub fn event(domain : Domain, data : Json) -> Unit {
  if session.val is Some(current) &&
    !current.retired &&
    current.capabilities.contains(domain) {
    (current.send)(message(current.id, "event", domain, data))
  }
}

///|
pub fn publisher(domain : Domain) -> ((String) -> Unit)? {
  if owns(domain) {
    Some(raw => {
      let data = @json.parse(raw) catch { _ => Json::null() }
      state(domain, data)
    })
  } else {
    None
  }
}

///|
fn Session::finish(
  self : Session,
  command : Command,
  outcome : Outcome,
) -> Unit {
  if self.pending.contains(command.request_id) {
    self.pending.remove(command.request_id)
    (self.send)(command.result(Some(outcome)))
  }
}

///|
fn Session::dispatch(self : Session, raw : String) -> Bool {
  let command : Command = @json.from_json(@json.parse(raw)) catch {
    _ => return false
  }
  guard command.document_id == self.id && !self.retired else { return false }
  // A duplicate in-flight ID belongs to the original caller. Sending a second
  // result with that ID would settle the original action prematurely.
  guard !self.pending.contains(command.request_id) else { return false }
  guard self.bindings.get(command.domain) is Some(binding) &&
    allows(command.domain) else {
    (self.send)(command.result(Some(Rejected)))
    return false
  }
  self.pending[command.request_id] = command
  let mut admitted = false
  let mut early : Outcome? = None
  let ok = (binding.perform)(command, outcome => {
    if admitted {
      self.finish(command, outcome)
    } else if early is None {
      early = Some(outcome)
    }
  })
  if !ok {
    self.finish(command, Rejected)
  } else {
    (self.send)(command.result(None))
    admitted = true
    if early is Some(outcome) {
      self.finish(command, outcome)
    }
  }
  ok
}

///|
pub fn bind(
  domain : Domain,
  perform : (Command, (Outcome) -> Unit) -> Bool,
  on_visibility? : (Bool) -> Unit,
) -> () -> Unit {
  guard session.val is Some(current) &&
    !current.retired &&
    current.capabilities.contains(domain) else {
    return () => ()
  }
  let binding = { perform, on_visibility, }
  current.bindings[domain] = binding
  if on_visibility is Some(changed) {
    changed(foreground.val is Some(layer) && layer.visible(domain))
  }
  () => {
    if current.bindings.get(domain) is Some(active) &&
      physical_equal(active, binding) {
      current.bindings.remove(domain)
    }
  }
}

///|
pub fn retire() -> Unit {
  if session.val is Some(current) && !current.retired {
    current.retired = true
    stop_hosted_surfaces()
    current.bindings.clear()
    for command in current.pending.values().to_array() {
      current.finish(command, Rejected)
    }
  }
}
