///|
/// Only snapshots are replaceable. Results and one-shot events never enter this queue.
let retry_delays_ms : Array[Int32] = [100, 500, 2000]

///|
// language = javascript
extern "js" fn retry_after(ms : Int32, run : () -> Unit) -> () -> Unit =
  #|(ms, run) => {
  #|  const timer = setTimeout(run, ms);
  #|  return () => clearTimeout(timer);
  #|}

///|
fn Session::stop_retry(self : Session) -> Unit {
  if self.cancel_retry is Some(cancel) {
    cancel()
    self.cancel_retry = None
  }
  self.retry_index = 0
}

///|
/// Keep complete image baselines in memory. Only elide unchanged images on a
/// normal update to an editor that already received them.
fn Session::wire_state(self : Session, domain : Domain, data : Json) -> Json {
  if domain == ComposerControls &&
    !self.undelivered.contains(domain) &&
    data is Object(fields) &&
    data is { "editorToken": String(token), "images": Array(images), .. } &&
    !images.is_empty() &&
    self.snapshots.get(domain)
    is Some({ "editorToken": String(previous), "images": Array(sent), .. }) &&
    previous == token &&
    sent == images {
    let delta = fields.copy()
    delta["images"] = Json::null()
    return Json::object(delta)
  }
  data
}

///|
fn Session::send_state(self : Session, domain : Domain, data : Json) -> Unit {
  let waiting = self.undelivered
  let blocked = match domain {
    Account | Page | Appearance => false
    Presentation | Sidebar | Workspaces | CloudHistory =>
      waiting.contains(Account)
    ComposerControls =>
      waiting.contains(Composer) ||
      waiting.contains(Presentation) ||
      waiting.contains(Account)
    _ => waiting.contains(Presentation) || waiting.contains(Account)
  }
  if !blocked &&
    self.deliver(
      message(self.id, "state", domain, self.wire_state(domain, data)),
    ) {
    self.snapshots[domain] = data
    waiting.remove(domain)
  } else {
    waiting[domain] = data
  }
}

///|
fn Session::schedule_retry(self : Session) -> Unit {
  if self.undelivered.is_empty() {
    self.stop_retry()
  } else if self.cancel_retry is None &&
    retry_delays_ms.get(self.retry_index) is Some(delay) {
    self.retry_index += 1
    self.cancel_retry = Some(
      retry_after(delay, () => {
        self.cancel_retry = None
        self.retry_pending()
      }),
    )
  }
}

///|
fn Session::retry_pending(self : Session) -> Unit {
  guard !self.retired && !self.undelivered.is_empty() else { return }
  let parents = [Account, Presentation, Composer]
  for domain in parents {
    if self.undelivered.get(domain) is Some(data) {
      self.send_state(domain, data)
    }
  }
  for domain in self.undelivered.keys().to_array() {
    if !parents.contains(domain) {
      self.send_state(domain, self.undelivered[domain])
    }
  }
  self.schedule_retry()
}

///|
/// A foreground transition may be the first sign of recovery after the last timer.
pub fn retry_states() -> Unit {
  if session.val is Some(current) {
    current.retry_pending()
  }
}

///|
pub fn state(domain : Domain, data : Json) -> Unit {
  guard active_session(domain) is Some(current) else { return }
  let data = presentation_data(domain, data)
  let waiting = current.undelivered
  if domain == Composer && waiting.contains(ComposerControls) {
    let same_editor = data is { "token": String(token), "covered": False, .. } &&
      waiting[ComposerControls] is { "editorToken": String(owner), .. } &&
      token == owner
    if !same_editor {
      waiting.remove(ComposerControls)
    }
  }
  let changed = waiting.contains(domain) ||
    current.snapshots.get(domain) != Some(data)
  if current.retry_index == retry_delays_ms.length() &&
    current.cancel_retry is None {
    if changed {
      waiting[domain] = data
    }
    current.retry_pending()
  } else if changed {
    current.send_state(domain, data)
  }
  current.schedule_retry()
}
