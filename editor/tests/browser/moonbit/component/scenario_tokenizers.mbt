///|
/// The editor's MoonBit tokenizer factory, for scenarios that highlight
/// MoonBit sources.
fn scenario_moonbit_tokenizers() -> () -> @highlight.Tokenizer {
  guard @syntax_languages.tokenizer_factory("moonbit") is Some(create) else {
    abort("the editor languages have no moonbit")
  }
  create
}
