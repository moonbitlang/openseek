///|
pub const InputId : String = "page-find-input"

///|
#derive(Eq, Debug)
pub(all) enum Target {
  Transcript
  Preview
}

///|
pub fn Target::wire(self : Target) -> String {
  match self {
    Transcript => "transcript"
    Preview => "preview"
  }
}

///|
#derive(Eq, Debug)
pub struct State {
  open : Bool
  target : Target
  scope : String
  query : String
  index : Int32
  current : Int32
  total : Int32
}

///|
pub(all) enum Msg {
  QueryChanged(String)
  Step(Bool)
  Counted(scope~ : String, query~ : String, current~ : Int32, total~ : Int32)
  Close
}

///|
pub fn State::closed() -> State {
  {
    open: false,
    target: Transcript,
    scope: "",
    query: "",
    index: 0,
    current: 0,
    total: 0,
  }
}

///|
pub fn State::is_open(self : State) -> Bool {
  self.open
}

///|
pub fn State::target(self : State) -> Target {
  self.target
}

///|
pub fn State::scope(self : State) -> String {
  self.scope
}

///|
pub fn State::query(self : State) -> String {
  self.query
}

///|
pub fn State::index(self : State) -> Int32 {
  self.index
}

///|
fn sanitize_seed(seed : String?) -> String? {
  match seed {
    Some(text) if !text.is_empty() &&
      text.length() <= 200 &&
      !text.contains("\n") &&
      !text.contains("\r") => Some(text)
    _ => None
  }
}

///|
/// Open (or re-target) Find for `target` and `scope`. A single-line selection
/// seed replaces the query; otherwise an existing query is retained while a
/// changed target/scope resets match counts for the new surface.
pub fn State::open_for(
  self : State,
  target : Target,
  scope : String,
  seed? : String,
) -> State {
  let query = match sanitize_seed(seed) {
    Some(seeded) => seeded
    None => self.query
  }
  let same_run = self.open &&
    self.target == target &&
    self.scope == scope &&
    self.query == query
  if same_run {
    self
  } else {
    { open: true, target, scope, query, index: 0, current: 0, total: 0, }
  }
}

///|
/// Close Find while retaining the last query text so a subsequent Cmd/Ctrl+F
/// in the same session can prefill it cleanly.
pub fn State::dismissed(self : State) -> State {
  if !self.open {
    self
  } else {
    { ..self, open: false, scope: "", index: 0, current: 0, total: 0, }
  }
}

///|
pub fn State::with_query(self : State, query : String) -> State {
  if query.is_empty() {
    { ..self, query: "", index: 0, current: 0, total: 0, }
  } else {
    { ..self, query, index: 0, }
  }
}

///|
pub fn State::stepped(self : State, backward~ : Bool) -> State {
  if self.total <= 0 {
    { ..self, index: 0, }
  } else {
    let base = (self.current - 1).max(0)
    let delta = if backward { -1 } else { 1 }
    let next = ((base + delta) % self.total + self.total) % self.total
    { ..self, index: next, }
  }
}

///|
pub fn State::counted(
  self : State,
  scope~ : String,
  query~ : String,
  current~ : Int32,
  total~ : Int32,
) -> State {
  guard self.open && self.scope == scope && self.query == query else {
    return self
  }
  if total <= 0 {
    { ..self, index: 0, current: 0, total: 0, }
  } else {
    let clamped = current.clamp(min=1, max=total)
    { ..self, index: clamped - 1, current: clamped, total, }
  }
}
