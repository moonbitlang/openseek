///|
/// Whether the user supplied `name` on the command line rather than the
/// built-in default filling it in.
pub fn explicitly_provided(matches : @argparse.Matches, name : String) -> Bool {
  matches.sources.get(name) is Some(Argv)
}

///|
/// Read the explicit model-native reasoning effort override (`--reasoning-effort`
/// / `OPENSEEK_REASONING_EFFORT`), normalized to lowercase, or `None` when blank.
pub fn reasoning_effort(matches : @argparse.Matches) -> String? {
  match matches.values.get("reasoning-effort") {
    Some([raw, ..]) if !raw.is_blank() => Some(raw.trim().to_lower().to_owned())
    _ => None
  }
}

///|
/// Parse only the configured thinking mode without parsing `--model`.
pub fn thinking_mode(
  matches : @argparse.Matches,
) -> @deepseek.ThinkingMode raise {
  match matches {
    { values: { "thinking": [thinking, ..], .. }, .. } =>
      @deepseek.ThinkingMode::parse(thinking)
    _ => fail("missing parsed thinking default")
  }
}

///|
/// Resolve the model, thinking mode, and optional endpoint from parsed arguments.
pub fn agent_settings(
  matches : @argparse.Matches,
) -> (@deepseek.Model, @deepseek.ThinkingMode, String?) raise {
  match matches {
    { values: { "model": [model, ..], "api-url": [api_url, ..], .. }, .. } =>
      (
        @deepseek.Model::parse(model),
        thinking_mode(matches),
        match api_url.trim() {
          "" => None
          url => Some("\{url}")
        },
      )
    _ => fail("missing parsed agent defaults")
  }
}

///|
/// Read the launcher's custom model window. Absent or invalid values leave
/// the saved or default window in effect.
pub fn context_window() -> Int32? {
  parse_context_window(@env.get_env_var("OPENSEEK_CONTEXT_WINDOW"))
}

///|
fn parse_context_window(raw : String?) -> Int32? {
  guard raw is Some(value) else { return None }
  let window : Int32 = @string.from_str(value.trim()) catch { _ => return None }
  if window > 0 {
    Some(window)
  } else {
    None
  }
}

///|
/// `None` — no flag, no env — means turns bounded by the model's context
/// window (the engine's own default), not by a step count.
pub fn max_steps(matches : @argparse.Matches) -> Int32? raise {
  optional_positive_int(matches, "max-steps")
}

///|
/// `None` — no flag, no env — keeps the engine's default automatic
/// context-checkpoint continuation budget (`20`); `Some(0)` stops at the first
/// context window.
pub fn max_context_continuations(matches : @argparse.Matches) -> Int32? raise {
  match matches.values.get("max-context-continuations") {
    Some([input, ..]) =>
      Some(@cli.parse_non_negative_int(input, "--max-context-continuations"))
    _ => None
  }
}

///|
/// Optional soft token threshold for automatic context compaction. `None` — no
/// flag, no env — keeps the model's default 70% context-window ceiling.
pub fn compaction_limit(matches : @argparse.Matches) -> Int32? raise {
  optional_positive_int(matches, "compaction-limit")
}

///|
/// A positive-integer option, or `None` when no value was supplied for `name`.
/// The rejection message names the flag (`--<name>`), exactly as the
/// hand-written copies did.
fn optional_positive_int(
  matches : @argparse.Matches,
  name : String,
) -> Int32? raise {
  match matches.values.get(name) {
    Some([input, ..]) => Some(@cli.parse_positive_int(input, "--\{name}"))
    _ => None
  }
}

///|
/// Model-request retry overrides. `None` for either half means the DeepSeek
/// client keeps its own default, so the defaults live in exactly one place
/// (`@client.Client`) and are never restated here.
///
/// The pair is forwarded as `retry_attempts?, retry_backoff_ms?` down to every
/// in-process `@client.Client`; `export_retry_overrides` carries it to child
/// processes.
pub fn retry_overrides(matches : @argparse.Matches) -> (Int32?, Int32?) raise {
  let attempts = optional_positive_int(matches, "retry-attempts")
  let backoff_ms = optional_positive_int(matches, "retry-backoff-ms")
  (attempts, backoff_ms)
}

///|
/// Write the resolved retry overrides back into this process's environment, so
/// that a child sees exactly what this process resolved.
///
/// `--retry-attempts 2` and `OPENSEEK_RETRY_ATTEMPTS=2` must mean the same
/// thing to a subagent, and before this a child got only the second: nothing
/// injects these on the child command line, and separate spawn sites
/// would each have to — the review gate and
/// the workflow scout and worker runners, the last two reachable only through
/// the `SubrunInjection` handoff an `mbtx` snippet receives. Children do
/// inherit the environment (`@process.spawn(inherit_env=true)`), so writing
/// the flag back covers them all at once. It is also the shape `--api-key`
/// already has: argv carries what a child cannot otherwise know, and the
/// environment carries the rest.
///
/// A value that arrived from the environment is rewritten unchanged.
pub fn export_retry_overrides(matches : @argparse.Matches) -> Unit raise {
  let (attempts, backoff_ms) = retry_overrides(matches)
  if attempts is Some(attempts) {
    @env.set_env_var("OPENSEEK_RETRY_ATTEMPTS", "\{attempts}")
  }
  if backoff_ms is Some(backoff_ms) {
    @env.set_env_var("OPENSEEK_RETRY_BACKOFF_MS", "\{backoff_ms}")
  }
  match @cli.resolve_chat_provider(matches) {
    OpenAIOAuth => @env.set_env_var("OPENSEEK_PROVIDER", "openai_oauth")
    ApiKey => @env.unset_env_var("OPENSEEK_PROVIDER")
  }
  match reasoning_effort(matches) {
    Some(effort) => @env.set_env_var("OPENSEEK_REASONING_EFFORT", effort)
    None => ()
  }
  if max_context_continuations(matches) is Some(continuations) {
    @env.set_env_var("OPENSEEK_MAX_CONTEXT_CONTINUATIONS", "\{continuations}")
  }
  if compaction_limit(matches) is Some(limit) {
    @env.set_env_var("OPENSEEK_COMPACTION_LIMIT", "\{limit}")
  }
}

///|
/// Join task arguments and reject an empty task.
pub fn task_text(matches : @argparse.Matches) -> String raise {
  let task = match matches {
    { values: { "task": words, .. }, .. } => words.join(" ").trim()
    _ => ""
  }
  if task.is_empty() {
    fail("task description is required for agent runs")
  }
  "\{task}"
}

///|
/// The dedicated `--deepseek-api-key`/`$DEEPSEEK` credential, trimmed, or
/// `None` when blank: what `web_search` uses on a non-DeepSeek model run.
pub fn deepseek_api_key(matches : @argparse.Matches) -> String? {
  match matches {
    { values: { "deepseek-api-key": [key, ..], .. }, .. } if !key.is_blank() =>
      Some(key.trim().to_owned())
    _ => None
  }
}

///|
/// Explicit search endpoint (`OPENSEEK_WEB_SEARCH_URL`), trimmed, or `None`
/// when absent or blank. Used by hosts such as MoonBit 365 to route
/// `web_search` through a DeepSeek `/v1/tools/search`-compatible proxy.
pub let web_search_url : String? = parse_web_search_url(
  @env.get_env_var("OPENSEEK_WEB_SEARCH_URL"),
)

///|
fn parse_web_search_url(raw : String?) -> String? {
  guard raw is Some(url) && !url.is_blank() else { return None }
  Some(url.trim().to_owned())
}

///|
/// The ordered `--mcp-config` paths. Explicit arguments replace the single
/// environment fallback; empty values name no file.
pub fn mcp_config_paths(matches : @argparse.Matches) -> Array[String] {
  matches.values
  .get("mcp-config")
  .unwrap_or([])
  .filter(path => !path.is_empty())
}

///|
/// The `--skills-dir` paths, in order; empty values name no directory.
pub fn skills_dirs(matches : @argparse.Matches) -> Array[String] {
  matches.values
  .get("skills-dir")
  .unwrap_or([])
  .filter(path => !path.is_empty())
}
