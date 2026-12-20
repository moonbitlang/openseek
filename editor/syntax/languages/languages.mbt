///| The languages the editor highlights, chosen from the shared highlighting
/// engine (`bobzhang/codemirror-lang`).

///|
/// MoonBit, JavaScript with its TypeScript and JSON dialects, Markdown, the
/// Moon configuration files, CSS with SCSS and Less, HTML (with embedded
/// scripts and styles), SQL and its dialects, TOML and YAML, with every alias
/// the engine gives them (`mbt`, `mbtx`, `js`, `ts`, `md`, `moon.pkg`, `yml`,
/// `postgresql`, ...). Markdown also serves fenced code blocks and MoonBit's
/// `#|` blocks, which embed it.
///
/// Every language here is linked into each bundle that imports this package.
pub let registry : @highlight.Registry = @highlight.Registry::new(
  [
    ..@highlight_moonbit.languages(),
    ..@highlight_javascript.languages(),
    ..@highlight_markdown.languages(),
    ..@highlight_moon_config.languages(),
    ..@highlight_css.languages(),
    ..@highlight_htmlmixed.languages(),
    ..@highlight_sql.languages(),
    ..@highlight_toml.languages(),
    ..@highlight_yaml.languages(),
  ],
) catch {
  clash => abort("editor highlighting languages clash: \{clash}")
}

///|
/// Editor language ids whose names differ from the engine's.
let engine_names : ReadOnlyArray[(String, String)] = [
  ("moonbit-config", "moon_config"),
  // The engine's `html` is markup only; `htmlmixed` also highlights the
  // `<script>` and `<style>` bodies with the JavaScript and CSS languages.
  ("html", "htmlmixed"),
  ("htm", "htmlmixed"),
]

///|
/// The editor language ids that hosts register for highlighting, each a name
/// `registry` knows directly or through `engine_names`. Registering
/// `markdown` only colours models whose language is `markdown`; whether a
/// Markdown file is rendered or shown as source stays the host's choice.
pub let editor_language_ids : ReadOnlyArray[String] = [
  "moonbit", "javascript", "typescript", "json", "markdown", "moonbit-config", "css",
  "scss", "less", "html", "sql", "toml", "yaml",
]

///|
/// The engine name for an editor language id, a Markdown fence's info string,
/// or an engine name or alias.
fn engine_name(name : String) -> String {
  match engine_names.search_by(entry => entry.0 == name) {
    Some(index) => engine_names[index].1
    None => name
  }
}

///|
/// A fresh tokenizer for an editor language id, a Markdown fence's info
/// string, or any engine name or alias, or `None` when the editor does not
/// highlight it. Each call builds a new tokenizer; keep it for as long as
/// its states are kept.
pub fn create_tokenizer(name : String) -> @highlight.Tokenizer? {
  registry.tokenizer(engine_name(name))
}

///|
/// A tokenizer factory for `name`, for `Languages::set_tokens_provider`, or
/// `None` when the editor does not highlight it. The factory builds a fresh
/// tokenizer on every call.
pub fn tokenizer_factory(name : String) -> (() -> @highlight.Tokenizer)? {
  let engine_name = engine_name(name)
  let lowered = engine_name.to_lower()
  guard registry.names().iter().any(known => known.to_lower() == lowered) else {
    return None
  }
  Some(() => {
    guard registry.tokenizer(engine_name) is Some(tokenizer) else {
      abort("the immutable registry lost \{engine_name}")
    }
    tokenizer
  })
}

///|
/// Calls `register` with every id in `editor_language_ids` and its tokenizer
/// factory, for a host's `Languages::set_tokens_provider`.
pub fn register_editor_languages(
  register : (String, () -> @highlight.Tokenizer) -> Unit,
) -> Unit {
  for language_id in editor_language_ids {
    if tokenizer_factory(language_id) is Some(create) {
      register(language_id, create)
    }
  }
}
