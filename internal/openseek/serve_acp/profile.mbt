///|
/// What openseek has to know about one agent beyond the protocol. Behavior
/// follows what the agent advertises; nothing else here may branch on which
/// agent it is.
priv struct Profile {
  /// The `--agent` value, recorded as the session's owner.
  name : String
  label : String
  command : String
  args : Array[String]
  /// The mode in which the agent asks before it edits files. Its strictest
  /// one, so selecting it never loosens what the user configured there.
  ask_mode : String
  /// What to do when the command is missing.
  install : String
  /// What to do when the agent has no sign-in.
  sign_in : String
}

///|
let profiles : ReadOnlyArray[Profile] = [
  {
    name: "agy",
    label: "Antigravity",
    command: "agy",
    args: ["acp"],
    ask_mode: "default",
    install: "Install the Antigravity CLI so that `agy` is on your PATH.",
    sign_in: "Run `agy login` in a terminal, then try again.",
  },
  {
    name: "codex",
    label: "Codex",
    command: "codex-acp",
    args: [],
    ask_mode: "read-only",
    install: "Install it with `npm install -g @agentclientprotocol/codex-acp`.",
    sign_in: "Run `codex login` in a terminal, then try again.",
  },
]

///|
fn Profile::find(name : String) -> Profile raise {
  guard profiles.iter().find_first(profile => profile.name == name)
    is Some(profile) else {
    let known = profiles.iter().map(profile => profile.name).join(", ")
    fail("unknown --agent \{name}; expected one of: \{known}")
  }
  profile
}

///|
/// The environment the agent runs in: this process's own, without openseek's
/// settings, model keys, and the desktop host's tool grant. An agent signs in
/// by itself and must not be handed credentials meant for this engine.
fn agent_env(env : Map[String, String]) -> Map[String, String] {
  let kept : Map[String, String] = Map([])
  for name, value in env {
    let upper = name.to_upper()
    if !upper.has_prefix("OPENSEEK_") && !upper.has_prefix("DEEPSEEK") {
      kept[name] = value
    }
  }
  kept
}
