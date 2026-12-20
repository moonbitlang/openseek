///| State/frontier, safe-tokenize, heuristic, and cost branch evidence.

///|
priv suberror TokenTestError {
  TokenFailure
}

///|
priv struct TokenTestHarness {
  model_state : TokenizationModelState
  errors : Array[String]
}

///|
fn token_test_harness(lines : Array[String]) -> TokenTestHarness {
  let attached = Ref(0)
  let scheduler : Ref[TokenizationScheduler?] = Ref(None)
  let errors : Array[String] = []
  let model_state = test_tokenization_model_state(
    lines,
    "token-test",
    attached,
    false,
    Ref(false),
    scheduler,
    message => errors.push(message),
  )
  { model_state, errors, }
}

///|
fn logging_support(
  calls : Array[String],
  initial_calls : Ref[Int32],
) -> InternalTokenizationSupportAdapter {
  InternalTokenizationSupportAdapter(
    initial_state=() => {
      initial_calls.val += 1
      test_initial_state()
    },
    tokenize_encoded=(text, has_eol, state, _next_line) => {
      calls.push("\{text}:\{has_eol}:\{Repr(state)}")
      { tokens: [0, gap_metadata(0)], end_state: test_state("l"), }
    },
  )
}

///|
test "TrackingTokenizationStateStore advances, converges, and preserves final completion" {
  let initial = test_initial_state()
  let store = TrackingTokenizationStateStore(3)
  assert_true(store.get_first_invalid_end_state_line_number() == Some(1))
  guard store.get_first_invalid_line(initial) is Some(first) else {
    fail("expected first invalid line")
  }
  assert_eq(first.line_number, 1)
  assert_true(first.start_state == initial)
  let a = test_state("a")
  assert_true(store.set_end_state(1, a))
  assert_true(store.get_first_invalid_end_state_line_number() == Some(2))
  guard store.get_first_invalid_line(initial) is Some(second) else {
    fail("expected second invalid line")
  }
  assert_true(second.start_state == a)
  assert_true(store.set_end_state(2, a))
  assert_true(store.get_first_invalid_end_state_line_number() == Some(3))
  assert_true(store.set_end_state(3, a))
  assert_true(store.all_states_valid())
  assert_eq(store.get_first_invalid_end_state_line_number_or_max(), 0x7FFFFFFF)
  // Equal final state remains valid and reports no change.
  assert_false(store.set_end_state(3, a))
  assert_true(store.all_states_valid())
  // Changed middle state invalidates exactly its successor.
  assert_true(store.set_end_state(2, test_state("b")))
  assert_true(store.get_first_invalid_end_state_line_number() == Some(3))
}

///|
test "TokenizerWithStateStore demands through line and records hasEOL true" {
  let harness = token_test_harness(["one", "two", "three"])
  let calls : Array[String] = []
  let initial_calls = Ref(0)
  let tokenizer = TokenizerWithStateStoreAndTextModel(
    3,
    logging_support(calls, initial_calls),
    harness.model_state,
    @services.language_id_codec,
  )
  let builder = @common_tokens.ContiguousMultilineTokensBuilder()
  tokenizer.update_tokens_until_line(builder, 2)
  assert_eq(initial_calls.val, 1)
  assert_eq(calls.length(), 2)
  assert_true(calls[0].contains(":true:"))
  assert_true(calls[1].contains(":true:"))
  assert_true(
    tokenizer.base.store.get_first_invalid_end_state_line_number() == Some(3),
  )
  assert_eq(builder.finalize().length(), 1)
}

///|
test "findLikelyRelevantLines ignores whitespace and replays ancestors without EOL" {
  let harness = token_test_harness([
    "root", "  child", "    ", "    grandchild", "      target",
  ])
  let calls : Array[String] = []
  let support = logging_support(calls, Ref(0))
  let tokenizer = TokenizerWithStateStoreAndTextModel(
    5,
    support,
    harness.model_state,
    @services.language_id_codec,
  )
  let state = tokenizer.guess_start_state(5)
  assert_true(state == test_state("l"))
  assert_eq(calls.length(), 3)
  for call in calls {
    assert_true(call.contains(":false:"))
  }
}

///|
test "safe_tokenize missing and failing support reports then returns language fallback" {
  let harness = token_test_harness(["abc"])
  let state = test_state("s")
  let missing = safe_tokenize(
    @services.language_id_codec,
    "token-test",
    None,
    "abc",
    true,
    state,
    _ => None,
    harness.model_state,
  )
  assert_eq(missing.tokens.length(), 2)
  assert_eq(missing.tokens[0], 3)
  assert_true(missing.end_state == state)
  let failing = InternalTokenizationSupportAdapter(initial_state=() => state, tokenize_encoded=(
    _text,
    _has_eol,
    _state,
    _next_line,
  ) => raise TokenTestError::TokenFailure)
  let fallback = safe_tokenize(
    @services.language_id_codec,
    "token-test",
    Some(failing),
    "abc",
    false,
    state,
    _ => None,
    harness.model_state,
  )
  assert_eq(fallback.tokens[0], 3)
  assert_eq(harness.errors.length(), 1)
}

///|
test "start offset conversion uses next start and final raw UTF16 length" {
  let words : Array[UInt32] = [0, 11, 2, 22, 5, 33]
  start_offsets_to_end_offsets(words, 9)
  assert_eq(words[0], 2)
  assert_eq(words[2], 5)
  assert_eq(words[4], 9)
  assert_eq(words[1], 11)
  assert_eq(words[3], 22)
}

///|
/// Records each tokenized line with the line read ahead of it.
fn read_ahead_recording_support(
  calls : Array[String],
) -> InternalTokenizationSupportAdapter {
  InternalTokenizationSupportAdapter(initial_state=() => test_initial_state(), tokenize_encoded=(
    text,
    _has_eol,
    state,
    next_line,
  ) => {
    let next = match next_line(1) {
      Some(line) => line.to_owned()
      None => "<end>"
    }
    calls.push("\{text}->\{next}")
    { tokens: [0, gap_metadata(0)], end_state: state, }
  })
}

///|
test "demand and viewport tokenization read the model's following lines" {
  let harness = token_test_harness(["one", "two", "three"])
  let calls : Array[String] = []
  let tokenizer = TokenizerWithStateStoreAndTextModel(
    3,
    read_ahead_recording_support(calls),
    harness.model_state,
    @services.language_id_codec,
  )
  let builder = @common_tokens.ContiguousMultilineTokensBuilder()
  tokenizer.update_tokens_until_line(builder, 3)
  assert_eq(calls, ["one->two", "two->three", "three-><end>"])
}

///|
test "guessed start states replay ancestors with their own following lines" {
  // The nearest less-indented line wins, so `  child` is skipped in the
  // replay; `root` must still read it as its following line rather than the
  // next replayed ancestor, `  sibling`.
  let harness = token_test_harness([
    "root", "  child", "  sibling", "    leaf", "      target", "after",
  ])
  let calls : Array[String] = []
  let tokenizer = TokenizerWithStateStoreAndTextModel(
    6,
    read_ahead_recording_support(calls),
    harness.model_state,
    @services.language_id_codec,
  )
  let builder = @common_tokens.ContiguousMultilineTokensBuilder()
  let result = tokenizer.tokenize_heuristically(builder, 5, 6)
  assert_true(result.heuristic_tokens)
  assert_eq(calls, [
    "root->  child", "  sibling->    leaf", "    leaf->      target", "      target->after",
    "after-><end>",
  ])
}

///|
test "snapshot read-ahead reports lines past either end as absent" {
  let harness = token_test_harness(["a", "b"])
  let snapshot = harness.model_state.snapshot.val
  let from_first = snapshot_following_lines(snapshot, 1)
  assert_eq(from_first(1).map(line => line.to_owned()), Some("b"))
  assert_true(from_first(2) is None)
  assert_true(from_first(0) is None)
  assert_true(snapshot_following_lines(snapshot, 2)(1) is None)
  // Any distance a mode declared, however large, stays in bounds.
  assert_true(from_first(2147483647) is None)
}

///|
test "the engine adapter highlights lines that depend on the next line" {
  // A setext-style heading: a line is a heading when the next line is `===`.
  let setext = @highlight.Mode::new("setext", initial=(), lookahead=1, tokenize_line=(
    line,
    state,
    sink,
  ) => {
    if sink.next_line(1) is Some(next) && next.has_prefix("===") {
      sink.push(0, line.length(), @highlight.Tag::new(Heading))
    }
    state
  }).tokenizer()
  let harness = token_test_harness(["Title", "===", "Title"])
  let snapshot = harness.model_state.snapshot.val
  let support = engine_tokenizer_adapter(
    setext, @services.language_id_codec, "token-test",
  )
  let classes = [1, 2, 3].map(line_number => {
    let text = snapshot.line_text(line_number - 1)
    let result = safe_tokenize(
      @services.language_id_codec,
      "token-test",
      Some(support),
      text,
      true,
      setext.initial,
      snapshot_following_lines(snapshot, line_number),
      harness.model_state,
    )
    let tokens = @common_tokens.LineTokens(
      result.tokens,
      text,
      @services.language_id_codec,
    )
    tokens.inflate().get_class_name(0)
  })
  assert_eq(classes, ["mtk3", "mtk1", "mtk1"])
  assert_eq(harness.errors.length(), 0)
}
