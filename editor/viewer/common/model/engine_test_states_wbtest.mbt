///| Named engine states for state-store and adapter tests.
///
/// Engine states are opaque ids interned by one tokenizer, so tests obtain
/// distinct states by tokenizing a line whose text names the state.

///|
let test_state_tokenizer : @highlight.Tokenizer = @highlight.Mode::new(
  "test-states",
  initial="",
  tokenize_line=(line, state, _) => {
    if line.is_empty() {
      state
    } else {
      line.to_owned()
    }
  },
).tokenizer()

///|
/// The fixture tokenizer's initial state.
fn test_initial_state() -> @highlight.TokenizerState {
  test_state_tokenizer.initial
}

///|
/// A state distinct from the initial one for every non-empty `name`.
fn test_state(name : String) -> @highlight.TokenizerState {
  test_state_tokenizer.tokenize_line(
    name,
    test_state_tokenizer.initial,
    @highlight.TokenSink::new(Repair),
  )
}
