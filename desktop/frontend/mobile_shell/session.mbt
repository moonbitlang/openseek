///|
priv struct Binding {
  on_visibility : ((Bool) -> Unit)?
  perform : (Command, (Outcome) -> Unit) -> Bool
}

///|
priv struct Session {
  id : String
  capabilities : Array[Domain]
  composer_cloud_only : Bool
  post : (Json) -> Bool
  bindings : Map[Domain, Binding]
  snapshots : Map[Domain, Json]
  undelivered : Map[Domain, Json]
  mut cancel_retry : (() -> Unit)?
  mut retry_index : Int32
  pending : Map[String, Command]
  mut retired : Bool
}

///|
let session : Ref[Session?] = Ref(None)

///|
fn Session::new(
  id : String,
  capabilities : Array[Domain],
  post : (Json) -> Bool,
  composer_cloud_only~ : Bool = false,
) -> Session {
  {
    id,
    capabilities,
    composer_cloud_only,
    post,
    bindings: {},
    snapshots: {},
    undelivered: {},
    cancel_retry: None,
    retry_index: 0,
    pending: {},
    retired: false,
  }
}

///|
pub fn current_document_id() -> String? {
  session.val.bind(s => if s.retired { None } else { Some(s.id) })
}

///|
pub fn composer_cloud_only() -> Bool {
  session.val is Some({ composer_cloud_only: true, .. })
}

///|
pub fn owns(domain : Domain) -> Bool {
  session.val is Some(current) && current.capabilities.contains(domain)
}

///|
fn active_session(domain : Domain) -> Session? {
  guard session.val is Some(current) &&
    !current.retired &&
    current.capabilities.contains(domain) else {
    return None
  }
  Some(current)
}

///|
/// Retry idempotent messages once, in order, before a newer presentation
/// or its controls can overtake them.
fn Session::deliver(self : Session, body : Json) -> Bool {
  (self.post)(body) || (self.post)(body)
}

///|
/// iOS checks its current credential before clearing it, so a duplicate
/// sign-out is safe even if the first post reached the host before failing.
pub fn notify_signed_out() -> Unit {
  guard active_session(Account) is Some(current) else { return }
  let body = message(current.id, "event", Account, { "event": "signedOut" })
  ignore(current.deliver(body))
}

///|
pub(all) enum EventDelivery {
  Posted
  Unavailable
  Failed
}

///|
/// Returns Unavailable without posting if the domain has no active session.
/// Never replay a one-shot event, which may already have opened an external URL.
pub fn event(domain : Domain, data : Json) -> EventDelivery {
  guard active_session(domain) is Some(current) else { return Unavailable }
  if (current.post)(message(current.id, "event", domain, data)) {
    Posted
  } else {
    Failed
  }
}

///|
fn Session::finish(
  self : Session,
  command : Command,
  outcome : Outcome,
) -> Bool {
  guard self.pending.get(command.request_id) is Some(active) &&
    physical_equal(active, command) else {
    return false
  }
  let delivered = self.deliver(command.result(Some(outcome)))
  self.pending.remove(command.request_id)
  delivered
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
    ignore(self.deliver(command.result(Some(Rejected))))
    return false
  }
  self.pending[command.request_id] = command
  let mut admitted = false
  let mut early : Outcome? = None
  let ok = (binding.perform)(command, outcome => {
    if admitted {
      // Dispatch has returned. The host bounds its wait if both posts fail.
      ignore(self.finish(command, outcome))
    } else if early is None {
      early = Some(outcome)
    }
  })
  guard ok else {
    ignore(self.finish(command, Rejected))
    return false
  }
  // Acceptance is advisory. The action is already running and its terminal
  // result can settle the caller even if this notification is lost.
  ignore((self.post)(command.result(None)))
  admitted = true
  match early {
    Some(outcome) => self.finish(command, outcome)
    None => true
  }
}

///|
pub fn[A] Endpoint::bind(
  self : Endpoint[A],
  perform : (A, (Outcome) -> Unit) -> Bool,
  on_visibility? : (Bool) -> Unit,
) -> () -> Unit {
  let domain = self.domain
  guard active_session(domain) is Some(current) else { return () => () }
  let binding : Binding = {
    on_visibility,
    perform: (command, done) => {
      (self.decode)(command.action, command.data) is Some(action) &&
      perform(action, done)
    },
  }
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
    current.undelivered.clear()
    current.stop_retry()
    stop_hosted_surfaces()
    current.bindings.clear()
    for command in current.pending.values().to_array() {
      ignore(current.finish(command, Rejected))
    }
  }
}
