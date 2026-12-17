///|
/// Options the `openseek_tui` command declares beyond the shared agent ones.
/// Most are UI-only — meaningless to the headless `openseek` engine — so they
/// live only here, which keeps them out of `openseek`'s help and makes
/// `openseek --prompt x run` a clean error instead of a silent no-op.
/// `--system-prompt-file` and `--system-prompt-addendum-file` are the
/// exception: they mirror the engine's own prompt options and are forwarded on
/// its `serve` command line. They carry no env binding of their own, so an
/// inherited `OPENSEEK_SYSTEM_PROMPT_*` still reaches the engine unchanged.
pub fn tui_ui_options() -> Array[@argparse.OptionArg] {
  [
    OptionArg(
      "engine",
      long="engine",
      about="Agent engine command to spawn instead of the default (moonx running the pinned moonbitlang/openseek release); it must speak the serve JSONL protocol.",
    ),
    OptionArg(
      "prompt",
      long="prompt",
      about="Initial prompt to send once the UI opens.",
    ),
    OptionArg(
      "system-prompt-file",
      long="system-prompt-file",
      about="Read the system prompt of the session this launch creates from this file instead of the built-in prompt; a session that already exists keeps the prompt it stored.",
    ),
    OptionArg(
      "system-prompt-addendum-file",
      long="system-prompt-addendum-file",
      about="Append this file to the system prompt of the session this launch creates; a session that already exists keeps the prompt it stored.",
    ),
    OptionArg(
      "change-directory",
      short='C',
      long="change-directory",
      about="Run as if started in this directory: it becomes the workspace, and a relative --session-root or --engine path resolves against it.",
    ),
  ]
}

///|
/// The interactive UI's flags — UI-only, so not global (see `tui_ui_options`).
pub fn tui_ui_flags() -> Array[@argparse.FlagArg] {
  [
    FlagArg(
      "continue",
      long="continue",
      about="Resume the most recently active session in --session-root.",
    ),
  ]
}

///|
/// The `openseek_tui` command: the shared agent options declared directly
/// (non-global) alongside the UI-only ones. The module-root executable parses argv with
/// it; unit tests parse the same command in isolation.
pub fn cli_command() -> @argparse.Command {
  Command(
    "openseek_tui",
    about="OpenSeek terminal UI.",
    version="openseek_tui \{TuiModuleVersion} (openseek \{EngineModuleVersion})",
    options=[..@cli.agent_shared_options(), ..tui_ui_options()],
    flags=tui_ui_flags(),
  )
}

///|
/// Whether `--continue` asked to resume the latest session. Rejects the
/// combination with an explicit `--session`: the flags give two different
/// answers to "which conversation", and silently preferring either would
/// surprise whoever typed the other.
fn continue_requested(matches : @argparse.Matches) -> Bool raise {
  let (continue_flag, session) = match matches {
    {
      flags: {
        "continue"? : Some(continue_flag)
        | (None with continue_flag = false),
        ..
      },
      values: {
        "session"? : Some([session, ..])
        | (Some([]) | None with session = ""),
        ..
      },
      ..
    } => (continue_flag, session.trim())
  }
  if continue_flag && !session.is_empty() {
    fail(
      "--continue resumes the latest session; it cannot be combined with --session",
    )
  }
  continue_flag
}

///|
/// Swap in the most recently active durable session for `--continue`. With an
/// empty store the generated fresh session stands: there is nothing to
/// continue, and starting a new conversation beats refusing to launch.
async fn with_latest_session(config : AppConfig) -> AppConfig {
  match @store.SessionStore(config.session_root).latest() {
    Some(id) => { ..config, session_id: id, }
    None => config
  }
}

///|
/// Re-root `config` for `-C dir`, as if the TUI had been started in `dir`.
/// There is no process-wide chdir, so the workspace and every relative path
/// taken from another flag (`--session-root`, an `--engine` path) are resolved
/// here, and the processes the TUI spawns get `cwd` explicitly.
async fn in_directory(config : AppConfig, dir : String) -> AppConfig {
  let cwd = @fs.realpath(dir) catch {
    error => fail("cannot change directory to \{dir}: \{error}")
  }
  guard @fs.kind(cwd) is Directory else {
    fail("cannot change directory to \{dir}: not a directory")
  }
  // A bare engine name is a PATH lookup, not a path.
  let engine = if config.engine.contains("/") || config.engine.contains("\\") {
    resolve_in(cwd, config.engine)
  } else {
    config.engine
  }
  { ..config, cwd, session_root: resolve_in(cwd, config.session_root), engine, }
}

///|
/// `path` resolved against the absolute directory `dir`; an absolute `path`
/// (`/x`, `\\x`, or a drive-letter `C:...`) is returned unchanged.
fn resolve_in(dir : String, path : String) -> String {
  match path {
    ['/' | '\\', ..] | ['A'..<='Z' | 'a'..<='z', ':', ..] => path
    _ => "\{dir}/\{path}"
  }
}

///|
/// Session id for a TUI launch that did not pick one.
///
/// Conversation continuity is the TUI's default. The engine process may exit
/// between prompts and is respawned on the next one, so context only carries
/// across that restart through the durable session store — without a session,
/// the respawned engine would never have seen the earlier messages. The stamp
/// format lives in `SessionId::generated`, shared with the engine CLI's default
/// recording.
fn generated_session_id(now_ms : Int64) -> @agent_session.SessionId {
  @agent_session.SessionId::generated(prefix="tui", now_ms~)
}

///|
fn parse_config(
  matches : @argparse.Matches,
  recorded? : @store.SessionModel,
) -> AppConfig raise {
  let (
    api_url_input,
    session_input,
    session_root_input,
    engine_input,
    model_input,
    thinking_input,
    prompt_file_input,
    prompt_addendum_input,
  ) = match matches {
    {
      values: {
        "api-url": [api_url, ..],
        "session"? : Some([session, ..])
        | (Some([]) | None with session = ""),
        "session-root": [session_root, ..],
        "engine"? : Some([engine, ..])
        | (Some([]) | None with engine = ""),
        "model": [model, ..],
        "thinking": [thinking, ..],
        "system-prompt-file"? : Some([prompt_file, ..])
        | (Some([]) | None with prompt_file = ""),
        "system-prompt-addendum-file"? : Some([prompt_addendum, ..])
        | (Some([]) | None with prompt_addendum = ""),
        ..
      },
      ..
    } =>
      (
        api_url, session, session_root, engine, model, thinking, prompt_file, prompt_addendum,
      )
    _ => fail("missing parsed TUI defaults")
  }
  let cwd = @env.current_dir().unwrap_or(".")
  let explicit_session = match session_input.trim() {
    "" => None
    session => Some(@agent_session.SessionId("\{session}"))
  }
  let session_root_value = if explicit_session is Some(_) {
    let root = session_root_input.trim()
    guard !root.is_empty() else { fail("--session-root must not be empty") }
    "\{root}"
  } else {
    let root = session_root_input.trim().to_owned()
    if root.is_empty() {
      ".openseek"
    } else {
      root
    }
  }
  // An explicit --engine wins; otherwise spawn the sibling `openseek` engine
  // (see `default_engine`). Presence of a non-blank value, not a magic default
  // string, decides. A blank `--engine ""` counts as unset rather than an
  // empty command.
  let explicit_engine : String? = if engine_input.is_blank() {
    None
  } else {
    Some(engine_input)
  }
  // Enforced here rather than via argparse `required`: see `@cli.agent_shared_options`.
  let explicit_api_key_override = matches.sources.get("api-url") is Some(Argv) ||
    matches.sources.get("api-key") is Some(Argv) ||
    (
      matches.sources.get("model") is Some(Argv) &&
      @cli.is_builtin_non_openai_model(model_input)
    )
  let provider : @cli.ChatProvider = if matches.sources.get("provider")
    is Some(Argv | Env) {
    @cli.resolve_chat_provider(matches)
  } else if !explicit_api_key_override &&
    recorded is Some({ provider: Some("openai_oauth"), .. }) {
    OpenAIOAuth
  } else if !explicit_api_key_override &&
    recorded is Some({ provider: Some("ollama"), .. }) {
    Ollama
  } else {
    @cli.resolve_chat_provider(matches)
  }
  let raw_model_explicit = matches.sources.get("model") is Some(Argv | Env)
  let raw_api_url = match api_url_input.trim() {
    "" => None
    url => Some("\{url}")
  }
  let (model, model_explicit, api_url, api_key) : (
    @deepseek.Model,
    Bool,
    String?,
    String,
  ) = match provider {
    ApiKey => {
      let model = @deepseek.Model::parse(model_input)
      if model is Custom(_, ..) && raw_api_url is None {
        fail("an --api-url is required for custom model \{model}")
      }
      guard @cli.resolve_api_key(model, matches) is Some(api_key) else {
        fail("an API key is required for \{model}: pass --api-key")
      }
      (model, raw_model_explicit, raw_api_url, api_key)
    }
    Ollama => {
      let model : @deepseek.Model = if raw_model_explicit &&
        !model_input.is_blank() {
        Custom(model_input.trim().to_owned(), context_window=1_000_000)
      } else {
        match recorded {
          Some({ model: Custom(name, context_window~), .. }) =>
            Custom(name, context_window~)
          _ =>
            fail(
              "a model is required for --provider ollama: pass --model <name> (see `ollama list`)",
            )
        }
      }
      let api_url = @cli.normalize_ollama_api_url(raw_api_url.unwrap_or(""))
      let api_key = @cli.resolve_api_key(model, matches).unwrap_or(
        @cli.OllamaPlaceholderApiKey,
      )
      (model, raw_model_explicit, Some(api_url), api_key)
    }
    OpenAIOAuth => {
      if matches.sources.get("api-url") is Some(Argv) {
        fail("--api-url is not supported with --provider openai-oauth")
      }
      let use_supplied_model = match matches.sources.get("model") {
        Some(Argv) => true
        Some(Env) =>
          !model_input.is_blank() &&
          !@cli.is_builtin_non_openai_model(model_input)
        _ => false
      }
      let model : @deepseek.Model = if use_supplied_model {
        let slug = model_input.trim().to_owned()
        if slug.is_empty() {
          fail("a model needs a name")
        }
        if matches.sources.get("model") is Some(Argv) &&
          @cli.is_builtin_non_openai_model(slug) {
          fail("model \{slug} does not belong to provider openai-oauth")
        }
        Custom(slug, context_window=400_000)
      } else if recorded
        is Some(
          {
            model: Custom(slug, context_window~),
            provider: Some("openai_oauth"),
            ..
          },
        ) {
        Custom(slug, context_window~)
      } else {
        Custom("openai-oauth", context_window=400_000)
      }
      (model, use_supplied_model, None, "")
    }
  }
  let (engine, engine_args_prefix, engine_version) = match explicit_engine {
    Some(engine) => (engine, [], None)
    None => {
      let (engine, args_prefix) = default_engine()
      (engine, args_prefix, Some(EngineModuleVersion))
    }
  }
  {
    provider,
    model_explicit,
    api_key,
    api_url,
    model,
    cwd,
    max_steps: match matches {
      { values: { "max-steps": [input, ..], .. }, .. } =>
        Some(@cli.parse_positive_int(input, "--max-steps"))
      _ => None
    },
    max_context_continuations: match matches {
      { values: { "max-context-continuations": [input, ..], .. }, .. } =>
        Some(@cli.parse_non_negative_int(input, "--max-context-continuations"))
      _ => None
    },
    retry_attempts: match matches {
      { values: { "retry-attempts": [input, ..], .. }, .. } =>
        Some(@cli.parse_positive_int(input, "--retry-attempts"))
      _ => None
    },
    retry_backoff_ms: match matches {
      { values: { "retry-backoff-ms": [input, ..], .. }, .. } =>
        Some(@cli.parse_positive_int(input, "--retry-backoff-ms"))
      _ => None
    },
    // Parsed eagerly so a typo fails at launch with a CLI error instead of
    // inside the first turn's engine run.
    thinking: @deepseek.ThinkingMode::parse(thinking_input),
    reasoning_effort: match matches.values.get("reasoning-effort") {
      Some([raw, ..]) if !raw.is_blank() =>
        Some(raw.trim().to_lower().to_owned())
      _ => None
    },
    session_id: match explicit_session {
      Some(id) => id
      None => generated_session_id(@env.now().reinterpret_as_int64())
    },
    session_root: session_root_value,
    system_prompt_file: prompt_file_option(prompt_file_input),
    system_prompt_addendum_file: prompt_file_option(prompt_addendum_input),
    engine,
    engine_args_prefix,
    engine_version,
  }
}

///|
/// The `moonbitlang/openseek` release the default engine runs. It must equal the
/// version this module imports in `moon.mod` (`engine_version_wbtest.mbt` keeps
/// them in step), so the spawned engine speaks exactly the `serve` protocol and
/// session format the UI was compiled against.
const EngineModuleVersion : String = "0.9.3"

///|
/// This `moonbitlang/openseek_tui` module's own version. It moves in lockstep
/// with `EngineModuleVersion` (`engine_version_wbtest.mbt` verifies it against
/// `version` in `moon.mod`).
const TuiModuleVersion : String = EngineModuleVersion

///|
/// Format the engine version for display in the status banner.
fn format_engine_version(version : String?) -> String {
  match version {
    Some(version) => "v\{version}"
    None => "unknown"
  }
}

///|
/// The single-line status banner shown on startup and in response to `/status`:
/// names the TUI version, the openseek engine version, and the session id so
/// the conversation is resumable later with `--session <id>`.
fn status_banner(config : AppConfig) -> String {
  "OpenSeek TUI v\{TuiModuleVersion} · openseek \{format_engine_version(config.engine_version)} · session \{config.session_id.value()}"
}

///|
/// The engine command when `--engine` is unset: the pinned `moonbitlang/openseek`
/// release run through `moonx`, which downloads its published linear-Wasm build
/// from the mooncakes registry once, verifies and caches it, and runs it under
/// `moonrun` (no local compilation). The engine is never
/// looked up on `PATH` or beside this binary, so a stale or mismatched
/// `openseek` install can never be picked up by accident.
fn default_engine() -> (String, Array[String]) {
  ("moonx", ["moonbitlang/openseek@\{EngineModuleVersion}"])
}

///|
/// When `--engine` names a `.wasm` file, run that file with `moonrun`.
/// `moonrun` accepts its own flags before `--`, so the engine's `--help`,
/// `--version`, and `serve` arguments are placed after `--`.
fn AppConfig::with_wasm_runner(self : AppConfig) -> AppConfig {
  if self.engine.has_suffix(".wasm") {
    { ..self, engine: "moonrun", engine_args_prefix: [self.engine, "--"], }
  } else {
    self
  }
}

///|
/// The initial prompt to send when the UI opens, from `--prompt` (empty → none).
/// There is no free-form positional: a bare non-subcommand token is a typo the
/// top-level dispatcher rejects rather than silently treats as a prompt.
fn initial_task(matches : @argparse.Matches) -> String? {
  match matches {
    {
      values: {
        "prompt"? : Some([prompt, ..])
        | (Some([]) | None with prompt = ""),
        ..
      },
      ..
    } =>
      match prompt.trim() {
        "" => None
        prompt => Some("\{prompt}")
      }
  }
}

///|
/// The slash commands the TUI offers. They name and describe themselves, and
/// say whether they take multi-line text.
fn tui_slash_commands() -> Array[@ui.SlashCommandSpec] {
  [
    SlashCommandSpec(name="exit", description="exit the TUI"),
    SlashCommandSpec(
      name="compact",
      description="summarize and compact the conversation",
    ),
    SlashCommandSpec(
      name="loop",
      description="recurring prompt: /loop [--max <n>] <interval> <prompt> | off | status | pause | resume",
    ),
    SlashCommandSpec(
      name="goal",
      description="standing goal: /goal | /goal set <text> | /goal clear",
    ),
    SlashCommandSpec(
      name="ultrareview",
      description="review this branch with the review swarm: /ultrareview [focus]",
      multiline_arguments=true,
    ),
    SlashCommandSpec(
      name="simplify",
      description="sweep packages for simplifications: /simplify [width] [options] [-- focus]",
      multiline_arguments=true,
    ),
    SlashCommandSpec(
      name="shrink",
      description="shrink the public API, one stacked PR per round: /shrink [focus]",
      multiline_arguments=true,
    ),
    SlashCommandSpec(
      name="dream",
      description="consolidate sessions into project memory: /dream [focus]",
      multiline_arguments=true,
    ),
    SlashCommandSpec(
      name="inspect",
      description="watch this session live in the browser (starts the session viewer)",
    ),
    SlashCommandSpec(
      name="status",
      description="show TUI and openseek versions and session status",
    ),
    SlashCommandSpec(name="skills", description="list installed skills"),
  ]
}

///|
async fn run_tui(config : AppConfig, initial : String?) -> Unit {
  @ui.with_ui(
    config=Config(composer_max_rows=4, slash_commands=tui_slash_commands()),
    ui => run_app(config, initial, ui),
  )
}

///|
/// Resolve a configured skills directory against `cwd` using the same
/// platform-aware path rules as the engine (`internal/workspace_path`).
fn resolve_skills_dir(cwd : String, path : String) -> String {
  if @path.Path(path).is_absolute() {
    path
  } else {
    @path.Path(cwd).join(Path(path)).normalize().to_string()
  }
}

///|
async fn run_app(config : AppConfig, initial : String?, ui : @ui.Ui) -> Unit {
  let state = State::State(config)
  let messages = @async.Queue(kind=Unbounded)
  let library_dir = @skill_library.global_library_dir().map(dir => {
    resolve_skills_dir(config.cwd, dir)
  })
  append_session_history(state, ui)
  // Show the status banner on startup (same line as `/status`) so the TUI and
  // openseek versions and generated session id are immediately visible.
  ui.append_item(Response(status_banner(config)))
  refresh_ui(ui, state)
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true) <| () => { read_ui_events(ui, messages) }
    group.spawn_bg(no_wait=true) <| () => { tick_ui(messages) }
    match initial {
      Some(task) => messages.put(UiInput(Steer(Prompt(task))))
      None => ()
    }
    run_message_loop(state, ui, group, messages, library_dir)
  })
}

///|
/// The outcome of the engine's `--help` preflight.
priv enum EngineProbe {
  Usable
  /// The command could not be exec'd: not found or not executable.
  NotLaunchable
  /// It ran but exited non-zero; carries the exit code and the tail of its
  /// merged output, which is where `moonx` explains a failed download.
  Failed(Int32, String)
}

///|
/// Whether the engine is usable enough to launch. The agent engine is spawned
/// fresh per task (and only once the user submits one), so a missing, non-
/// executable, or non-`openseek`-like engine would otherwise surface deep inside
/// the running UI. We probe it once at startup with the configured engine command
/// plus `--help`, which is part of the engine contract: like `openseek`, any
/// `--engine` replacement must accept `--help` as a side-effect-free no-op that
/// exits 0 — it makes no API call, and its output is captured so it never reaches
/// the terminal. For the default `moonx` engine this probe is also where the
/// pinned release is downloaded on first launch. `ENOENT`/`EACCES` (not
/// found / not executable) and a non-zero exit both mean unusable. Any other
/// failure is unexpected and re-raised rather than mislabeled as a bad engine.
async fn probe_engine(
  engine : String,
  args_prefix : Array[String],
) -> EngineProbe {
  try {
    let args = [..args_prefix, "--help"]
    let result = @process.run(
      engine,
      args,
      stdout=Collect,
      stderr=DuplicateStdout,
      inherit_env=true,
    )
    if result.exit_code == 0 {
      Usable
    } else {
      Failed(
        result.exit_code,
        output_tail(result.stdout_text() catch { _ => "" }),
      )
    }
  } catch {
    @os_error.OsError(NotFound | AccessDenied, ..) => NotLaunchable
    err => raise err
  }
}

///|
/// The last few non-blank lines of `text`, for quoting a failed probe.
fn output_tail(text : String) -> String {
  let lines = text
    .split("\n")
    .map(line => line.trim_end())
    .filter(line => !line.is_empty())
    .to_array()
  let start = if lines.length() > 5 { lines.length() - 5 } else { 0 }
  lines[start:].map(line => "  \{line}").join("\n")
}

///|
/// How long the preflight runs before saying why it is slow. A cached `moonx`
/// engine answers `--help` in well under this, so the notice appears only
/// while the first launch downloads the pinned release.
const SlowProbeNoticeMs : Int32 = 1500

///|
/// `probe_engine`, telling the user on stderr when it takes long enough to be a
/// first-launch download rather than a cached start.
async fn probe_engine_with_notice(config : AppConfig) -> EngineProbe {
  let mut probe : EngineProbe = Usable
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true) <| () => {
      @async.sleep(SlowProbeNoticeMs)
      @stdio.stderr.text.write(
        "Preparing engine '\{config.engine_display()}' (the first launch downloads it)…\n",
      ) catch {
        _ => ()
      }
    }
    probe = probe_engine(config.engine, config.engine_args_prefix)
  })
  probe
}

///|
/// Explain an unusable engine, with advice that depends on whether it is the
/// default `moonx` engine or an explicit `--engine`.
fn engine_probe_error(config : AppConfig, probe : EngineProbe) -> String {
  let is_default = config.engine == default_engine().0 &&
    config.engine_args_prefix == default_engine().1
  let lines = []
  match probe {
    Usable => return ""
    NotLaunchable if is_default =>
      lines.push(
        "error: engine '\{config.engine_display()}' is not usable: `moonx` was not found on PATH.",
      )
    NotLaunchable =>
      lines.push(
        "error: engine '\{config.engine_display()}' is not usable: it must be on PATH, executable, and accept `--help` (exit 0) the way openseek does.",
      )
    Failed(code, tail) => {
      lines.push(
        "error: engine '\{config.engine_display()}' is not usable: `--help` exited with code \{code}.",
      )
      if !tail.is_empty() {
        lines.push("Its output ended with:")
        lines.push(tail)
      }
    }
  }
  if is_default {
    lines.push(
      "The default engine runs through moonx, part of the MoonBit toolchain; its first launch downloads the pinned openseek release, so it needs network access to mooncakes.io.",
    )
    lines.push(
      "Install MoonBit, or pass --engine <path> to an openseek binary.",
    )
  } else {
    lines.push(
      "Pass --engine <path> to a working openseek binary, or omit --engine to run the pinned release through moonx.",
    )
  }
  lines.join("\n")
}

///|
/// Maximum time to wait for an explicit `--engine`'s `--version` reply.
/// Best-effort only: a timeout falls back to `unknown` without blocking launch.
const EngineVersionProbeTimeoutMs : Int32 = 2000

///|
/// Parse an openseek version token from `--version` stdout. Accepts `openseek
/// <ver>`, `v<ver>`, or `<ver>` on the first non-blank line; rejects unrelated
/// output (such as help text or another tool's multi-word banner) so custom
/// engines that ignore `--version` show `unknown` rather than noise.
fn parse_engine_version(output : String) -> String? {
  let first_line = for line in output.split("\n") {
    let trimmed = line.trim()
    if !trimmed.is_empty() {
      break Some(trimmed)
    }
  } nobreak {
    None
  }
  guard first_line is Some(line) else { return None }
  let without_name = line.strip_prefix("openseek ").unwrap_or(line).trim()
  let token = without_name.strip_prefix("v").unwrap_or(without_name)
  guard !token.is_empty() && token.contains(".") else { return None }
  let valid = for ch in token; first = true {
    if first && !(ch is ('0'..<='9')) {
      break false
    }
    if !(ch is ('0'..<='9' | 'a'..<='z' | 'A'..<='Z' | '.' | '-' | '+' | '_')) {
      break false
    }
    continue false
  } nobreak {
    true
  }
  if valid {
    Some(token.to_owned())
  } else {
    None
  }
}

///|
/// Best-effort version probe for an explicit `--engine` binary. Runs
/// `<engine> [args_prefix...] --version` with empty stdin and a short timeout
/// so an older engine or stub that rejects or ignores `--version` never blocks
/// or fails startup.
async fn probe_engine_version(
  engine : String,
  args_prefix : Array[String],
) -> String? {
  let args = [..args_prefix, "--version"]
  let outcome = @async.with_timeout_opt(EngineVersionProbeTimeoutMs, () => {
    @process.run(
      engine,
      args,
      stdin=Empty,
      stdout=Collect,
      stderr=Discard,
      inherit_env=true,
    )
  }) catch {
    error if @async.is_being_cancelled() => raise error
    _ => return None
  }
  guard outcome is Some(result) && result.exit_code == 0 else { return None }
  let stdout = result.stdout_text() catch { _ => return None }
  parse_engine_version(stdout)
}

///|
async fn preflight_recorded_model(
  matches : @argparse.Matches,
) -> @store.SessionModel? {
  let want_continue = continue_requested(matches)
  let explicit_session : @agent_session.SessionId? = match matches {
    { values: { "session"? : Some([s, ..]), .. }, .. } if !s.is_blank() =>
      Some(SessionId("\{s.trim()}"))
    _ => None
  }
  guard want_continue || explicit_session is Some(_) else { return None }
  let raw_root = match matches {
    { values: { "session-root": [r, ..], .. }, .. } if !r.is_blank() =>
      r.trim().to_owned()
    _ => ".openseek"
  }
  let session_root = match matches {
    { values: { "change-directory": [dir, ..], .. }, .. } => {
      let cwd = @fs.realpath(dir) catch { _ => return None }
      resolve_in(cwd, raw_root)
    }
    _ => raw_root
  }
  let store = @store.SessionStore(session_root)
  let target_id = if want_continue {
    store.latest() catch {
      _ => None
    }
  } else {
    explicit_session
  }
  match target_id {
    Some(id) => store.model(id) catch { _ => None }
    None => None
  }
}

///|
/// Run the interactive UI from already-parsed argparse `matches` — the
/// `openseek_tui` command at the module root owns parsing and calls here.
pub async fn run(matches : @argparse.Matches) -> Unit {
  let recorded = preflight_recorded_model(matches)
  let mut config = parse_config(matches, recorded?)
  if matches is { values: { "change-directory": [dir, ..], .. }, .. } {
    config = in_directory(config, dir)
  }
  // Resolve -C paths before wrapping a `.wasm` engine, so moonrun's argv
  // carries the resolved file.
  config = config.with_wasm_runner()
  if continue_requested(matches) {
    config = with_latest_session(config)
  }
  reject_prompt_for_existing_session(config)
  if config.provider is OpenAIOAuth {
    let store_path = @openai_oauth.default_store_path()
    let status = @openai_oauth.status(path=store_path) catch {
      err => fail("failed to read OpenAI OAuth status: \{err}")
    }
    guard status.signed_in else {
      fail("OpenAI OAuth sign-in is required: run `openseek auth login openai`")
    }
    if !config.model_explicit && config.model.to_string() == "openai-oauth" {
      let cached = @openai_oauth.load_cached_models(path=store_path) catch {
        _ => []
      }
      if @openai_oauth.default_model_slug(cached) is Some(slug) {
        let window = @openai_oauth.find_model(cached, slug)
          .bind(info => info.context_window)
          .unwrap_or(400_000)
        config = { ..config, model: Custom(slug, context_window=window), }
      }
    }
  }
  // Fail before the terminal UI takes over the screen if the engine is unusable,
  // rather than dropping the user into a UI that dies on the first task.
  let probe = probe_engine_with_notice(config)
  if !(probe is Usable) {
    println(engine_probe_error(config, probe))
    @env.exit(1)
  }
  if config.engine_version is None {
    config = {
      ..config,
      engine_version: probe_engine_version(
        config.engine,
        config.engine_args_prefix,
      ),
    }
  }
  // with_ui opens the controlling terminal independently of stdin/stdout.
  // Redirected streams are fine; failure to open the terminal propagates to
  // the command's stderr error handler before the UI starts drawing.
  run_tui(config, initial_task(matches))
}

///|
test "cli accepts no initial task" {
  let parsed = cli_command().parse(argv=[], env={ "DEEPSEEK": "test-key" })
  assert_true(initial_task(parsed) is None)
  let config = parse_config(parsed)
  assert_eq(config.api_key, "test-key")
  assert_true(config.api_url is None)
  assert_true(config.max_steps is None)
  // With no --engine, the pinned openseek release runs through moonx.
  assert_eq(config.engine, "moonx")
  @debug.assert_eq(config.engine_args_prefix, ["moonbitlang/openseek@0.9.3"])
  assert_eq(config.engine_version, Some(EngineModuleVersion))
  // No --session still converses in a session: a generated per-launch id, so
  // consecutive prompts share context instead of running amnesiac one-shots.
  assert_true(config.session_id.value().has_prefix("tui-"))
  assert_eq(config.session_root, ".openseek")
}

///|
test "cli parses api url" {
  let parsed = cli_command().parse(argv=[], env={
    "DEEPSEEK": "test-key",
    "OPENSEEK_API_URL": " https://proxy.example/v1/chat/completions ",
  })
  guard parse_config(parsed).api_url is Some(url) else {
    fail("expected api url")
  }
  assert_eq(url, "https://proxy.example/v1/chat/completions")
}

///|
test "cli uses provider API keys only for their models" {
  let kimi = cli_command().parse(argv=[], env={
    "KIMI": "kimi-key",
    "OPENSEEK_MODEL": "kimi-k2.7-code-highspeed",
  })
  let kimi_config = parse_config(kimi)
  assert_eq(kimi_config.api_key, "kimi-key")
  assert_true(kimi_config.model is Kimi(K27CodeHighSpeed))
  let glm = cli_command().parse(argv=[], env={
    "GLM": "glm-key",
    "OPENSEEK_MODEL": "glm-5.3",
  })
  let glm_config = parse_config(glm)
  assert_eq(glm_config.api_key, "glm-key")
  assert_true(glm_config.model is Glm(G53))
  // A provider-specific key only applies to models from that provider.
  let deepseek = cli_command().parse(argv=[], env={
    "KIMI": "kimi-key",
    "GLM": "glm-key",
  })
  let _ = parse_config(deepseek) catch {
    error => {
      assert_true("\{error}".contains("an API key is required"))
      return
    }
  }
  fail("a non-DeepSeek key was accepted for a DeepSeek model")
}

///|
test "generated session ids are timestamped and directory-safe" {
  assert_eq(generated_session_id(0).value(), "tui-19700101-000000-000")
  assert_eq(generated_session_id(86_399_999).value(), "tui-19700101-235959-999")
  // 2026-06-10T03:14:07.089Z
  assert_eq(
    generated_session_id(1_781_061_247_089).value(),
    "tui-20260610-031407-089",
  )
}

///|
test "cli parses and validates thinking controls" {
  let parsed = cli_command().parse(argv=["--thinking", "high"], env={
    "DEEPSEEK": "test-key",
  })
  let config = parse_config(parsed)
  assert_true(config.thinking is High)
  let bad = cli_command().parse(argv=["--thinking", "sometimes"], env={
    "DEEPSEEK": "test-key",
  })
  let _ = parse_config(bad) catch {
    error => {
      assert_true("\{error}".contains("unknown thinking mode"))
      return
    }
  }
  fail("invalid thinking mode accepted")
}

///|
test "cli accepts an initial prompt and max steps" {
  let parsed = cli_command().parse(
    argv=[
      "--max-steps", "5", "--max-context-continuations", "0", "--prompt", "inspect project",
    ],
    env={ "DEEPSEEK": "test-key" },
  )
  assert_true(initial_task(parsed) == Some("inspect project"))
  let config = parse_config(parsed)
  assert_true(config.max_steps is Some(5))
  assert_true(config.max_context_continuations is Some(0))
  assert_eq(
    engine_extra_env(config).get("OPENSEEK_MAX_CONTEXT_CONTINUATIONS"),
    Some("0"),
  )
}

///|
test "cli parses the retry overrides" {
  let parsed = cli_command().parse(
    argv=["--retry-attempts", "1", "--retry-backoff-ms", "250"],
    env={ "DEEPSEEK": "test-key" },
  )
  let config = parse_config(parsed)
  assert_true(config.retry_attempts is Some(1))
  assert_true(config.retry_backoff_ms is Some(250))
  let defaults = parse_config(
    cli_command().parse(argv=[], env={ "DEEPSEEK": "test-key" }),
  )
  assert_true(defaults.retry_attempts is None)
  let _ = parse_config(
    cli_command().parse(argv=["--retry-attempts", "0"], env={
      "DEEPSEEK": "test-key",
    }),
  ) catch {
    error => {
      assert_true("\{error}".contains("--retry-attempts"))
      return
    }
  }
  fail("a zero --retry-attempts was accepted")
}

///|
test "cli rejects unknown option before initial task" {
  let _ = cli_command().parse(argv=["--xxy", "he"], env={
    "DEEPSEEK": "test-key",
  }) catch {
    error => {
      assert_true("\{error}".contains("unexpected argument '--xxy' found"))
      return
    }
  }
  fail("unknown option accepted as initial task")
}

///|
test "no --prompt means no initial task" {
  let parsed = cli_command().parse(argv=[], env={ "DEEPSEEK": "test-key" })
  assert_true(initial_task(parsed) is None)
}

///|
test "cli accepts session configuration" {
  let parsed = cli_command().parse(
    argv=["--session", "demo", "--session-root", "/tmp/openseek-sessions"],
    env={ "DEEPSEEK": "test-key" },
  )
  let config = parse_config(parsed)
  assert_eq(config.session_id.value(), "demo")
  assert_eq(config.session_root, "/tmp/openseek-sessions")
}

///|
test "cli rejects empty session root when session is active" {
  let parsed = cli_command().parse(
    argv=["--session", "demo", "--session-root", ""],
    env={ "DEEPSEEK": "test-key" },
  )
  let _ = parse_config(parsed) catch {
    error => {
      assert_true("\{error}".contains("--session-root"))
      return
    }
  }
  fail("empty session root accepted")
}

///|
test "cli accepts --continue and rejects combining it with --session" {
  let parsed = cli_command().parse(argv=["--continue"], env={
    "DEEPSEEK": "test-key",
  })
  assert_true(continue_requested(parsed))
  let conflicted = cli_command().parse(
    argv=["--continue", "--session", "demo"],
    env={ "DEEPSEEK": "test-key" },
  )
  let _ = continue_requested(conflicted) catch {
    error => {
      assert_true("\{error}".contains("cannot be combined with --session"))
      return
    }
  }
  fail("--continue with --session accepted")
}

///|
test "the default engine is the pinned openseek release under moonx" {
  let config = parse_config(
    cli_command().parse(argv=[], env={ "DEEPSEEK": "k" }),
  )
  assert_eq(config.engine, "moonx")
  @debug.assert_eq(config.engine_args_prefix, [
    "moonbitlang/openseek@\{EngineModuleVersion}",
  ])
  // The prefix sits between `moonx` and the engine's own subcommand.
  @debug.assert_eq(config.engine_serve_args()[:2].to_owned(), [
    "moonbitlang/openseek@\{EngineModuleVersion}",
    "serve",
  ])
}

///|
test "the retired --engine-mode option is refused" {
  // One persistent-or-respawned `serve` engine is the only mode; a script
  // still passing the old option learns so instead of being ignored.
  let _ = cli_command().parse(argv=["--engine-mode", "serve"], env={
    "DEEPSEEK": "k",
  }) catch {
    _ => return
  }
  fail("--engine-mode was accepted")
}

///|
test "cli overrides the engine binary" {
  let parsed = cli_command().parse(argv=["--engine", "./fake-engine"], env={
    "DEEPSEEK": "test-key",
  })
  let config = parse_config(parsed)
  assert_eq(config.engine, "./fake-engine")
  @debug.assert_eq(config.engine_args_prefix, [])
  assert_eq(config.engine_version, None)
}

///|
test "a wasm engine runs under moonrun" {
  let wasm = parse_config(
    cli_command().parse(argv=["--engine", "build/openseek.wasm"], env={
      "DEEPSEEK": "k",
    }),
  ).with_wasm_runner()
  assert_eq(wasm.engine, "moonrun")
  @debug.assert_eq(wasm.engine_args_prefix, ["build/openseek.wasm", "--"])
  // The engine subcommand follows `--`, which ends moonrun's own flags.
  @debug.assert_eq(wasm.engine_serve_args()[:3].to_owned(), [
    "build/openseek.wasm", "--", "serve",
  ])
  let native = parse_config(
    cli_command().parse(argv=["--engine", "./openseek.exe"], env={
      "DEEPSEEK": "k",
    }),
  ).with_wasm_runner()
  assert_eq(native.engine, "./openseek.exe")
  @debug.assert_eq(native.engine_args_prefix, [])
}

///|
test "cli reports tui and pinned openseek versions for --version and -V" {
  for flag in ["--version", "-V"] {
    guard @argparse.parse_outcome(cli_command(), argv=[flag]) is Version(text) else {
      fail("expected Version outcome for \{flag}")
    }
    assert_eq(
      text,
      "openseek_tui \{TuiModuleVersion} (openseek \{EngineModuleVersion})",
    )
  }
}

///|
test "parse_engine_version extracts openseek version tokens and rejects noise" {
  assert_eq(parse_engine_version("openseek 0.8.1\n"), Some("0.8.1"))
  assert_eq(
    parse_engine_version("  openseek v0.8.1-rc1+abc  \n"),
    Some("0.8.1-rc1+abc"),
  )
  assert_eq(parse_engine_version("0.8.1\n"), Some("0.8.1"))
  assert_eq(parse_engine_version("v0.8.1"), Some("0.8.1"))
  assert_eq(
    parse_engine_version("\n  openseek 0.9.0\nextra line"),
    Some("0.9.0"),
  )
  assert_eq(parse_engine_version(""), None)
  assert_eq(parse_engine_version("   \n"), None)
  assert_eq(parse_engine_version("Usage: openseek [options]\n"), None)
  assert_eq(
    parse_engine_version("moon 0.1.20261126 (ccd306a 2026-11-26)\n"),
    None,
  )
  assert_eq(parse_engine_version("0.8.1 extra"), None)
  assert_eq(parse_engine_version("42"), None)
}

///|
async test "probe_engine_version returns None for missing or non-openseek binaries" {
  assert_eq(probe_engine_version("openseek-not-a-real-binary-xyz", []), None)
  // `moon --version` outputs a multi-word toolchain string, not an openseek
  // version, so the probe ignores it instead of surfacing unrelated text.
  assert_eq(probe_engine_version("moon", []), None)
}

///|
async test "probe_engine rejects a binary that cannot be exec'd" {
  assert_true(
    probe_engine("openseek-not-a-real-binary-xyz", []) is NotLaunchable,
  )
}

///|
async test "probe_engine accepts an engine whose --help exits 0" {
  // `moon` stands in for an engine that honors the `--help` no-op the probe
  // requires: `moon --help` exits 0 and, unlike `true`, `moon` is on PATH on
  // every platform the tests run on (including Windows native), so this stays
  // cross-platform.
  assert_true(probe_engine("moon", []) is Usable)
}

///|
test "output_tail keeps the last non-blank lines, indented" {
  assert_eq(output_tail(""), "")
  assert_eq(output_tail("a\n\n  b  \n"), "  a\n    b")
  assert_eq(output_tail("1\n2\n3\n4\n5\n6\n7\n"), "  3\n  4\n  5\n  6\n  7")
}

///|
test "engine_probe_error tailors its advice to the default engine" {
  let default_config = parse_config(
    cli_command().parse(argv=[], env={ "DEEPSEEK": "k" }),
  )
  let missing = engine_probe_error(default_config, NotLaunchable)
  assert_true(missing.contains("`moonx` was not found on PATH"))
  assert_true(missing.contains("Install MoonBit"))
  let offline = engine_probe_error(
    default_config,
    Failed(1, "  error: failed to fetch"),
  )
  assert_true(offline.contains("exited with code 1"))
  assert_true(offline.contains("  error: failed to fetch"))
  assert_true(offline.contains("network access"))
  let explicit = parse_config(
    cli_command().parse(argv=["--engine", "./fake"], env={ "DEEPSEEK": "k" }),
  )
  let bad = engine_probe_error(explicit, NotLaunchable)
  assert_true(bad.contains("omit --engine"))
  assert_false(bad.contains("Install MoonBit"))
}

///|
/// A prompt-file flag's value, or `None` when it is empty: the engine then
/// keeps whichever prompt it would use without the flag.
fn prompt_file_option(input : String) -> String? {
  match input.trim() {
    "" => None
    path => Some(path.to_owned())
  }
}

///|
/// Whether the durable store already holds a session file for `config`'s id.
/// `SessionStore::exists` tests only the directory, and the engine treats a
/// directory left behind by an interrupted launch — one with no session file —
/// as a fresh session, so the refusal must look at the file too.
async fn session_is_stored(config : AppConfig) -> Bool {
  let store = @store.SessionStore(config.session_root)
  guard store.exists(config.session_id) else { return false }
  let path = store.session_file(config.session_id) catch { _ => return false }
  @fs.exists(path)
}

///|
/// Refuse prompt files for a session that already exists. The engine assembles
/// a prompt only when it writes a new session's header; a resumed session keeps
/// the one it stored, so forwarding these files would silently do nothing.
/// Forking is how an existing conversation changes its prompt, so the refusal
/// names the fork that keeps this store and repeats the file that was refused.
async fn reject_prompt_for_existing_session(config : AppConfig) -> Unit {
  let (refused, fork_files) = match
    (config.system_prompt_file, config.system_prompt_addendum_file) {
    (Some(_), Some(_)) =>
      (
        "--system-prompt-file/--system-prompt-addendum-file", "--system-prompt-file <file> --system-prompt-addendum-file <file>",
      )
    (Some(_), None) => ("--system-prompt-file", "--system-prompt-file <file>")
    (None, Some(_)) =>
      ("--system-prompt-addendum-file", "--system-prompt-addendum-file <file>")
    (None, None) => return
  }
  guard session_is_stored(config) else { return }
  let id = config.session_id.value()
  fail(
    "\{refused} applies only when this launch creates the session, and session \{id} already exists with the system prompt it stored. Fork it to change the prompt:\n  openseek sessions fork \{id} --as <new-id> --dir \{config.cwd} --session-root \{config.session_root} \{fork_files}",
  )
}

///|
test "cli forwards system prompt files to the engine" {
  let parsed = cli_command().parse(
    argv=[
      "--session", "demo", "--system-prompt-file", "prompts/base.md", "--system-prompt-addendum-file",
      "prompts/extra.md",
    ],
    env={ "DEEPSEEK": "test-key" },
  )
  let config = { ..parse_config(parsed), cwd: ".", }
  assert_eq(config.system_prompt_file, Some("prompts/base.md"))
  assert_eq(config.system_prompt_addendum_file, Some("prompts/extra.md"))
  @debug.assert_eq(config.engine_serve_args(), [
    "moonbitlang/openseek@\{EngineModuleVersion}",
    "serve",
    "--session=demo",
    "--session-root=.openseek",
    "--dir=.",
    "--system-prompt-file=prompts/base.md",
    "--system-prompt-addendum-file=prompts/extra.md",
  ])
  // Without the flags the engine keeps its built-in prompt.
  let plain = {
    ..parse_config(
      cli_command().parse(argv=["--session", "demo"], env={
        "DEEPSEEK": "test-key",
      }),
    ),
    cwd: ".",
  }
  assert_true(plain.system_prompt_file is None)
  assert_true(plain.system_prompt_addendum_file is None)
  @debug.assert_eq(plain.engine_serve_args(), [
    "moonbitlang/openseek@\{EngineModuleVersion}",
    "serve",
    "--session=demo",
    "--session-root=.openseek",
    "--dir=.",
  ])
}

///|
test "cli openai-oauth strips ambient OPENSEEK_MODEL and OPENSEEK_API_URL and resumes recorded sessions" {
  // Without --model, engine_env removes inherited OPENSEEK_MODEL and OPENSEEK_API_URL
  // rather than setting empty strings that break argparse model parsing.
  let parsed = cli_command().parse(argv=["--provider", "openai-oauth"], env={
    "OPENSEEK_MODEL": "deepseek-flash",
    "OPENSEEK_API_URL": "https://proxy.example/v1",
  })
  let config = parse_config(parsed)
  assert_true(config.provider is OpenAIOAuth)
  assert_false(config.model_explicit)
  assert_eq(config.api_url, None)
  let child_env = engine_env(config, {
    "OPENSEEK_MODEL": "deepseek-flash",
    "OPENSEEK_API_URL": "https://proxy.example/v1",
  })
  assert_eq(child_env.get("OPENSEEK_PROVIDER"), Some("openai_oauth"))
  assert_eq(child_env.get("OPENSEEK_MODEL"), None)
  assert_eq(child_env.get("OPENSEEK_API_URL"), None)
  assert_eq(child_env.get("OPENSEEK_REASONING_EFFORT"), None)

  let effort_parsed = cli_command().parse(
    argv=["--provider", "openai-oauth", "--reasoning-effort", "Low"],
    env={},
  )
  let effort_config = parse_config(effort_parsed)
  assert_eq(effort_config.reasoning_effort, Some("low"))
  assert_eq(
    engine_env(effort_config, {}).get("OPENSEEK_REASONING_EFFORT"),
    Some("low"),
  )

  // Resuming a recorded openai_oauth session without --provider inherits OpenAIOAuth
  // even without DEEPSEEK set and keeps the recorded model for status display.
  let resume_parsed = cli_command().parse(argv=["--session", "s-oauth"], env={})
  let resumed = parse_config(resume_parsed, recorded={
    model: Custom("gpt-6.1-terra", context_window=350_000),
    thinking: High,
    provider: Some("openai_oauth"),
  })
  assert_true(resumed.provider is OpenAIOAuth)
  assert_false(resumed.model_explicit)
  assert_eq(resumed.model, Custom("gpt-6.1-terra", context_window=350_000))
}
