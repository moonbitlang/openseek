///|
/// The JSON file under a skills directory recording per-skill state
/// (e.g. `~/.openseek/skills/state.json`).
pub const StateFile : String = "state.json"

///|
const StateVersion : Int32 = 1

///|
#derive(Eq, Debug)
priv struct SkillState {
  enabled : Bool
}

///|
/// Per-skill state stored in a skills directory's `state.json`.
#derive(Eq, Debug)
struct State {
  skills : Map[String, SkillState]
}

///|
/// Failures while decoding a skills `state.json` file.
#derive(Eq, Debug)
pub suberror StateError {
  InvalidJson(String)
  InvalidSchema(String)
  UnsupportedVersion(Int32)
}

///|
pub impl Show for StateError with fn output(self, logger) {
  match self {
    InvalidJson(reason) => logger.write_string("invalid JSON: \{reason}")
    InvalidSchema(reason) => logger.write_string(reason)
    UnsupportedVersion(version) =>
      logger.write_string("unsupported state version: \{version}")
  }
}

///|
/// Create an empty state (every unlisted skill defaults to enabled).
pub fn State::State() -> State {
  { skills: Map([]), }
}

///|
/// Whether `id` is enabled in this state (defaults to `true` when unlisted).
pub fn State::is_enabled(self : State, id : String) -> Bool {
  match self.skills.get(id) {
    Some(entry) => entry.enabled
    None => true
  }
}

///|
/// Record an explicit enabled/disabled state for `id`.
pub fn State::set_enabled(self : State, id : String, enabled~ : Bool) -> Unit {
  self.skills[id] = { enabled, }
}

///|
/// Remove any recorded state for `id`, returning `true` if an entry was
/// present.
pub fn State::remove(self : State, id : String) -> Bool {
  guard self.skills.contains(id) else { return false }
  self.skills.remove(id)
  true
}

///|
/// Parse a `state.json` payload.
/// Expects `{ "version": 1, "skills": { "<slug>": { "enabled": true|false } } }`.
pub fn State::parse(text : String) -> State raise StateError {
  let json = @json.parse(text) catch { error => raise InvalidJson("\{error}") }
  guard json is Object(fields) else {
    raise InvalidSchema("state file must be a JSON object")
  }
  guard fields.get("version") is Some(Number(raw_version, ..)) else {
    raise InvalidSchema("state file must specify integer field \"version\"")
  }
  let version = raw_version.to_int()
  guard version.to_double() == raw_version else {
    raise InvalidSchema("state file field \"version\" must be an integer")
  }
  guard version == StateVersion else { raise UnsupportedVersion(version) }
  guard fields.get("skills") is Some(Object(raw_skills)) else {
    raise InvalidSchema("state file must specify object field \"skills\"")
  }
  let skills : Map[String, SkillState] = Map([])
  for id, value in raw_skills {
    guard value is Object(entry_fields) else {
      raise InvalidSchema("state file entry for \"\{id}\" must be an object")
    }
    let enabled = match entry_fields.get("enabled") {
      Some(True) => true
      Some(False) => false
      _ =>
        raise InvalidSchema(
          "state file entry for \"\{id}\" must specify boolean field \"enabled\"",
        )
    }
    skills[id] = { enabled, }
  }
  { skills, }
}

///|
/// Encode this state into canonical `state.json` text with lexicographically
/// sorted skill keys.
pub fn State::encode(self : State) -> String {
  let keys = self.skills.keys().collect()
  keys.sort_by((a, b) => a.lexical_compare(b))
  let encoded_skills : Map[String, Json] = Map([])
  for key in keys {
    if self.skills.get(key) is Some(entry) {
      encoded_skills[key] = { "enabled": Json::boolean(entry.enabled) }
    }
  }
  let json : Json = {
    "version": StateVersion,
    "skills": Json::object(encoded_skills),
  }
  "\{json.stringify(indent=2)}\n"
}

///|
async fn read_skills_state(dir : String) -> State {
  let text = @fs.read_text("\{dir}/\{StateFile}") catch { _ => return State() }
  State::parse(text) catch {
    _ => State()
  }
}
