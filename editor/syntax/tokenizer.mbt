///|
/// Registration change notification, the ported subset of Monaco's
/// `ITokenizationSupportChangedEvent`
/// (`vscode/src/vs/editor/common/languages.ts:2503-2506`).
pub struct TokenizationChangedEvent {
  changed_languages : Array[String]
  changed_color_map : Bool
}

///|
priv struct TokenizationSupportEntry {
  id : Int32
  create : () -> @highlight.Tokenizer
}

///|
/// Tokenization support keyed by language id, Monaco's
/// `TokenizationRegistry` (`common/languages.ts` /
/// `common/tokenizationRegistry.ts:12-113`). The process-wide instance is
/// `tokenization_registry` below; isolated instances remain constructible for
/// tests.
///
/// Deviation: Monaco stores `Color[] | null`; the viewer's existing styling
/// boundary consumes CSS expressions, so this package stores
/// `Array[String]?` without parsing, copying, or adding `Color` object
/// behavior.
///
/// Deviation: Monaco stores one tokenization support object per language. The
/// shared engine's `@highlight.Tokenizer` interns its states, and its state ids
/// mean nothing to another tokenizer, so each language registers a factory and
/// every model (or standalone rendering) creates its own tokenizer from it.
struct TokenizationRegistry {
  tokenizers : Map[String, TokenizationSupportEntry]
  next_id : Ref[Int32]
  did_change : @base_common.Emitter[TokenizationChangedEvent]
  mut color_map : Array[String]?
}

///|
/// Creates an empty tokenization registry with no color map, matching
/// `vscode/src/vs/editor/common/tokenizationRegistry.ts:20-24`.
fn TokenizationRegistry::new_impl() -> TokenizationRegistry {
  {
    tokenizers: Map([]),
    next_id: Ref(0),
    did_change: Emitter(),
    color_map: None,
  }
}

///|
/// Announces tokenization changes for the exact supplied language ids.
/// Mirrors `TokenizationRegistry.handleChange`
/// (`vscode/src/vs/editor/common/tokenizationRegistry.ts:26-31`): a language
/// change never claims that the encoded-token color map changed.
fn TokenizationRegistry::handle_change_impl(
  self : TokenizationRegistry,
  language_ids : Array[String],
) -> Unit {
  self.did_change.fire({
    changed_languages: language_ids,
    changed_color_map: false,
  })
}

///|
/// Registers or replaces the tokenization support for a language id and
/// fires `on_did_change`. Mirrors `TokenizationRegistry.register`
/// (`vscode/src/vs/editor/common/tokenizationRegistry.ts:33-43`); disposing the
/// returned handle removes the support only if it is still the active
/// registration (Monaco's `=== support` identity check, kept as a registration
/// id so factories need no identity comparison). `create` must return a fresh
/// tokenizer on every call.
pub fn TokenizationRegistry::register(
  self : TokenizationRegistry,
  language_id : String,
  create : () -> @highlight.Tokenizer,
) -> @base_common.Disposable {
  let id = self.next_id.val
  self.next_id.val = id + 1
  self.tokenizers[language_id] = { id, create, }
  // The pinned source installs before notification; the disposer returns
  // immediately when a newer registration owns the key.
  self.handle_change_impl([language_id])
  @base_common.Disposable::from(() => {
    if self.tokenizers.get(language_id) is Some(entry) && entry.id == id {
      self.tokenizers.remove(language_id)
      self.handle_change_impl([language_id])
    }
  })
}

///|
/// A fresh tokenizer for `language_id`, or `None` when unregistered (Monaco's
/// null tokenization fallback is the caller's choice). The factory
/// counterpart of `TokenizationRegistry.get`
/// (`vscode/src/vs/editor/common/tokenizationRegistry.ts:45-47`). Callers
/// keep the returned tokenizer for as long as they keep its states.
pub fn TokenizationRegistry::create_tokenizer(
  self : TokenizationRegistry,
  language_id : String,
) -> @highlight.Tokenizer? {
  self.tokenizers.get(language_id).map(entry => (entry.create)())
}

///|
/// Whether synchronous tokenization lookup for `language_id` is resolved.
/// Mirrors the two reachable branches of
/// `TokenizationRegistry.isResolved`
/// (`vscode/src/vs/editor/common/tokenizationRegistry.ts:81-93`). With no
/// lazy-factory API there is no pending state, so both registered and missing
/// languages are resolved.
fn TokenizationRegistry::is_resolved_impl(
  _self : TokenizationRegistry,
  _language_id : String,
) -> Bool {
  true
}

///|
/// Replaces the CSS color-expression map and announces the change for every
/// currently registered language in registry insertion order. This is the
/// reviewed `Color[]` to `Array[String]` reduction of
/// `TokenizationRegistry.setColorMap`
/// (`vscode/src/vs/editor/common/tokenizationRegistry.ts:95-101`).
fn TokenizationRegistry::set_color_map_impl(
  self : TokenizationRegistry,
  color_map : Array[String],
) -> Unit {
  self.color_map = Some(color_map)
  let changed_languages = [
    for language_id in self.tokenizers.keys() => language_id
  ]
  self.did_change.fire({ changed_languages, changed_color_map: true, })
}

///|
/// Returns the retained CSS color-expression map, or `None` before one is set.
/// Mirrors `TokenizationRegistry.getColorMap`
/// (`vscode/src/vs/editor/common/tokenizationRegistry.ts:103-105`).
fn TokenizationRegistry::get_color_map_impl(
  self : TokenizationRegistry,
) -> Array[String]? {
  self.color_map
}

///|
/// Returns the CSS expression at Monaco's literal
/// `ColorId.DefaultBackground = 2`, but only when the map length exceeds that
/// index (`vscode/src/vs/editor/common/tokenizationRegistry.ts:107-112`).
fn TokenizationRegistry::get_default_background_impl(
  self : TokenizationRegistry,
) -> String? {
  match self.color_map {
    Some(color_map) if color_map.length() > 2 => Some(color_map[2])
    _ => None
  }
}

///|
/// Subscribes to registration changes. Mirrors
/// `TokenizationRegistry.onDidChange`
/// (`vscode/src/vs/editor/common/tokenizationRegistry.ts:17-18`).
pub fn TokenizationRegistry::on_did_change(
  self : TokenizationRegistry,
  listener : (TokenizationChangedEvent) -> Unit,
) -> @base_common.Disposable {
  self.did_change.event(listener)
}

///|
/// The process-wide registry, Monaco's `export const TokenizationRegistry`
/// singleton (`common/languages.ts`). `Languages::set_tokens_provider`
/// (the `monaco.languages.setTokensProvider` analog) registers into it.
pub let tokenization_registry : TokenizationRegistry = TokenizationRegistry::new_impl()
