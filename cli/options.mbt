///|
let provider_api_key_options : Map[String, String] = {
  "DEEPSEEK": "deepseek-api-key",
  "KIMI": "kimi-api-key",
  "GLM": "glm-api-key",
}

///|
/// Chat authentication provider selected via `--provider` / `OPENSEEK_PROVIDER`.
///
/// `Ollama` is a local OpenAI-compatible endpoint preset: it supplies the
/// default loopback URL, needs no credential, and takes any model name the
/// running Ollama server serves.
#derive(Eq, Debug)
pub(all) enum ChatProvider {
  ApiKey
  OpenAIOAuth
  Ollama
}

///|
/// The OpenAI-compatible endpoint a local Ollama server exposes.
pub const OllamaDefaultApiUrl : String = "http://localhost:11434/v1/chat/completions"

///|
/// The credential sent to a keyless endpoint. Ollama ignores the header; the
/// engine's client requires a nonblank key, so the placeholder keeps the
/// request shape valid.
pub const OllamaPlaceholderApiKey : String = "unused"

///|
/// Normalize an Ollama endpoint to the full chat-completions URL.
///
/// Accepts the server root (`http://localhost:11434`), the OpenAI-compatible
/// root (`http://localhost:11434/v1`), or an already complete endpoint. A
/// value that is already a complete path is returned unchanged so a user can
/// point at a proxy that mirrors the API.
pub fn normalize_ollama_api_url(input : String) -> String {
  let url = input.trim()
  if url.is_empty() {
    return OllamaDefaultApiUrl
  }
  let trimmed = url.trim_end(chars="/").to_owned()
  if trimmed.has_suffix("/chat/completions") {
    return trimmed
  }
  if trimmed.has_suffix("/v1") {
    return trimmed + "/chat/completions"
  }
  trimmed + "/v1/chat/completions"
}

///|
/// Resolve the configured chat authentication provider from parsed CLI options.
pub fn resolve_chat_provider(matches : @argparse.Matches) -> ChatProvider raise {
  match matches.values.get("provider") {
    Some([raw, ..]) =>
      match raw.trim().to_lower() {
        "" | "api-key" | "api_key" => ApiKey
        "openai-oauth" | "openai_oauth" => OpenAIOAuth
        "ollama" => Ollama
        other =>
          fail(
            "unknown provider: \{other} (leave empty for API-key providers, or use openai-oauth or ollama)",
          )
      }
    _ => ApiKey
  }
}

///|
/// Return whether `slug` parses as one of OpenSeek's built-in non-OpenAI models
/// (`Deepseek`, `Kimi`, or `Glm`) rather than a custom/OpenAI model slug.
pub fn is_builtin_non_openai_model(slug : String) -> Bool {
  let trimmed = slug.trim().to_owned()
  if trimmed.is_empty() {
    return false
  }
  match
    (@deepseek.Model::parse(trimmed) catch {
      _ => Custom(trimmed, context_window=400_000)
    }) {
    Deepseek(_) | Kimi(_) | Glm(_) => true
    Custom(_, ..) => false
  }
}

///|
/// Resolve a nonblank chat key from the parsed options. An explicit
/// `--api-key` wins, followed by the selected provider's option or environment
/// variable, then `OPENSEEK_API_KEY`.
pub fn resolve_api_key(
  model : @deepseek.Model,
  matches : @argparse.Matches,
) -> String? {
  let generic_key = match matches.values.get("api-key") {
    Some([key, ..]) if !key.is_blank() => Some(key.trim().to_owned())
    _ => None
  }
  if matches.sources.get("api-key") is Some(Argv) && generic_key is Some(_) {
    return generic_key
  }
  if provider_api_key_options.get(model.api_key_env()) is Some(option) &&
    matches.values.get(option) is Some([key, ..]) &&
    !key.is_blank() {
    Some(key.trim().to_owned())
  } else {
    generic_key
  }
}

///|
/// Options shared by the agent-running mains (the root CLI here and the
/// `openseek_tui` binary in `moonbitlang/openseek_tui`): `--api-key`,
/// `--model`, `--api-url`, `--retry-attempts`, `--retry-backoff-ms`,
/// `--max-steps`, `--thinking`, `--session`, `--session-root`, plus the
/// provider-specific key options.
///
/// The root CLI installs these on its root command with `global=true`, so
/// they read the same value in any position — `openseek --api-key k run`,
/// `openseek run --api-key k` — and the engine subcommands inherit them rather
/// than redeclaring (redeclaring a global is a build error). `openseek_tui`
/// declares them non-global on its single command. `--api-key` is not
/// argparse-`required`: argparse enforces a parent's required options for
/// *every* subcommand, which would wrongly block key-free subcommands like
/// `sessions list`; presence is enforced where a key is actually needed.
/// `global` is a parameter so the TUI main can build a standalone (non-global)
/// command.
pub fn agent_shared_options(
  global~ : Bool = false,
) -> Array[@argparse.OptionArg] {
  [
    OptionArg(
      "provider",
      long="provider",
      env="OPENSEEK_PROVIDER",
      default_values=[""],
      global~,
      about="Chat authentication provider: leave empty for API-key providers, openai-oauth for ChatGPT Plus/Pro OAuth, or ollama for a local Ollama server.",
    ),
    OptionArg(
      "api-key",
      long="api-key",
      env=@deepseek.CustomApiKeyEnv,
      default_values=[""],
      global~,
      about="API key for the selected chat provider.",
    ),
    ..[
      for env, name in provider_api_key_options => {
        @argparse.OptionArg(
          name,
          long=name,
          env~,
          default_values=[""],
          global~,
          hidden=true,
        )
      }
    ],
    OptionArg(
      "model",
      long="model",
      env="OPENSEEK_MODEL",
      default_values=[@deepseek.Deepseek(V4Flash).to_string()],
      global~,
      about="Chat model: deepseek-flash, deepseek-v4-pro, kimi-k2.7-code, kimi-k2.7-code-highspeed, glm-5.3, glm-5.3-flash, any model id configured in Settings, or — with --provider ollama — any name the local server serves (see `ollama list`).",
    ),
    OptionArg(
      "api-url",
      long="api-url",
      env="OPENSEEK_API_URL",
      default_values=[""],
      global~,
      about="OpenAI-compatible chat completions endpoint.",
    ),
    OptionArg(
      "retry-attempts",
      long="retry-attempts",
      env="OPENSEEK_RETRY_ATTEMPTS",
      global~,
      about="Total tries per model request before giving up on a retryable failure (429, 5xx, or a transport error); 1 disables retrying. Omit for the client default.",
    ),
    OptionArg(
      "retry-backoff-ms",
      long="retry-backoff-ms",
      env="OPENSEEK_RETRY_BACKOFF_MS",
      global~,
      about="Initial retry delay in milliseconds (default 500). The delay doubles up to 60s.",
    ),
    OptionArg(
      "max-steps",
      long="max-steps",
      env="OPENSEEK_MAX_STEPS",
      global~,
      about="Maximum agent steps per turn; omit to bound turns by the model's context window instead (a checkpoint summary carries each turn into the next).",
    ),
    OptionArg(
      "max-context-continuations",
      long="max-context-continuations",
      env="OPENSEEK_MAX_CONTEXT_CONTINUATIONS",
      global~,
      about="Maximum automatic context-checkpoint continuations per turn (0 stops at the first context window; omit for the engine default of 20).",
    ),
    OptionArg(
      "thinking",
      long="thinking",
      env="OPENSEEK_THINKING",
      default_values=["high"],
      global~,
      about="Model thinking mode: no, high, or max; GLM maps no to low effort.",
    ),
    OptionArg(
      "reasoning-effort",
      long="reasoning-effort",
      env="OPENSEEK_REASONING_EFFORT",
      default_values=[""],
      global~,
      about="Explicit model-native reasoning effort for OpenAI OAuth models (e.g. low, medium, high, xhigh, max, ultra).",
    ),
    OptionArg(
      "session",
      long="session",
      global~,
      about="Create or resume this durable session id.",
    ),
    OptionArg(
      "session-root",
      long="session-root",
      default_values=[".openseek"],
      global~,
      about="Directory containing durable OpenSeek sessions.",
    ),
  ]
}
