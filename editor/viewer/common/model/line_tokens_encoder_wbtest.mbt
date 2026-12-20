///| Verifies the line-local encoder (`line_tokens_from_engine_tokens`): the
/// faithful `LineTokens` it produces carries a token segment per engine token
/// with inter-token gaps and trailing text filled by default-metadata tokens.

///|
fn assert_same_code_units(actual : String, expected : String) -> Unit raise {
  assert_eq(actual.length(), expected.length())
  for i in 0..<expected.length() {
    assert_eq(actual[i].to_int(), expected[i].to_int())
  }
}

///|
test "raw UTF16 encoder preserves lone surrogates pair halves FEFF and BMP boundaries" {
  let d800 = Int32::unsafe_to_char(0xD800).to_string()
  let dbff = Int32::unsafe_to_char(0xDBFF).to_string()
  let dc00 = Int32::unsafe_to_char(0xDC00).to_string()
  let dfff = Int32::unsafe_to_char(0xDFFF).to_string()
  let high = Int32::unsafe_to_char(0xD83D).to_string()
  let low = Int32::unsafe_to_char(0xDE0A).to_string()
  for held in [d800, dbff, dc00, dfff, high, low, "\u{FEFF}", "A"] {
    let line = "\{held}x"
    let words = encode_raw_start_offsets(
      [
        @highlight.Token::{
          start: 0,
          end: 1,
          tag: @highlight.Tag::new(Keyword),
        },
      ][:],
      line.length(),
    )
    assert_eq(words[0], 0)
    assert_eq(words[2], 1)
    start_offsets_to_end_offsets(words, line.length())
    let tokens = @common_tokens.LineTokens(
      words, line, @services.language_id_codec,
    )
    let view = tokens.inflate()
    assert_same_code_units(view.get_token_text(0), held)
    assert_same_code_units(view.get_token_text(1), "x")
  }
}

///|
test "engine encoder fills gaps and trailing text with default metadata" {
  let line = "let x = 1 "
  let tokens : Array[@highlight.Token] = [
    { start: 0, end: 3, tag: @highlight.Tag::new(Keyword), },
    { start: 8, end: 9, tag: @highlight.Tag::new(Number), },
  ]
  let lt = line_tokens_from_engine_tokens(
    line,
    tokens,
    @services.language_id_codec,
    language_id=3,
  )
  let view = lt.inflate()
  assert_eq(lt.get_count(), 4)
  // "let" | " x = " (gap) | "1" | " " (trailing gap)
  assert_eq(view.get_end_offset(0), 3)
  assert_eq(view.get_end_offset(1), 8)
  assert_eq(view.get_end_offset(2), 9)
  assert_eq(view.get_end_offset(3), 10)
  assert_eq(view.get_class_name(0), "mtk3")
  assert_eq(view.get_class_name(1), "mtk1")
  assert_eq(view.get_class_name(2), "mtk6")
  assert_eq(view.get_class_name(3), "mtk1")
  // Every segment, gaps included, carries the model's language id.
  for i in 0..<lt.get_count() {
    assert_eq(metadata_language_id(lt.get_metadata(i).to_uint()), 3)
  }
}

///|
test "engine encoder clamps tokens and encodes empty lines" {
  let empty = line_tokens_from_engine_tokens(
    "",
    [],
    @services.language_id_codec,
  )
  assert_eq(empty.get_count(), 1)
  assert_eq(empty.inflate().get_end_offset(0), 0)
  let clamped = line_tokens_from_engine_tokens(
    "ab",
    [{ start: 0, end: 5, tag: @highlight.Tag::new(Keyword), }],
    @services.language_id_codec,
  )
  assert_eq(clamped.get_count(), 1)
  assert_eq(clamped.inflate().get_end_offset(0), 2)
  assert_eq(clamped.inflate().get_class_name(0), "mtk3")
  // A token entirely past the line end adds no segment of its own.
  let beyond = line_tokens_from_engine_tokens(
    "ab",
    [{ start: 5, end: 8, tag: @highlight.Tag::new(Keyword), }],
    @services.language_id_codec,
  )
  assert_eq(beyond.get_count(), 1)
  assert_eq(beyond.inflate().get_end_offset(0), 2)
  assert_eq(beyond.inflate().get_class_name(0), "mtk1")
}

///|
test "engine encoder uses UTF-16 offsets around a surrogate pair" {
  // "😀" is two UTF-16 code units, so "x" starts at offset 2.
  let lt = line_tokens_from_engine_tokens(
    "😀x",
    [{ start: 2, end: 3, tag: @highlight.Tag::new(Keyword), }],
    @services.language_id_codec,
    language_id=4,
  )
  let view = lt.inflate()
  assert_eq(lt.get_count(), 2)
  assert_eq(view.get_end_offset(0), 2)
  assert_eq(view.get_end_offset(1), 3)
  assert_eq(view.get_class_name(0), "mtk1")
  assert_eq(view.get_class_name(1), "mtk3")
  for i in 0..<lt.get_count() {
    assert_eq(metadata_language_id(lt.get_metadata(i).to_uint()), 4)
  }
}

///|
test "engine MoonBit tokens encode to the existing palette" {
  guard @highlight.Registry::new(@highlight_moonbit.languages()).tokenizer(
      "moonbit",
    )
    is Some(tokenizer) else {
    fail("MoonBit is not registered")
  }
  let line = "pub fn f(x : Int) -> String { \"a\\n\" } // c"
  let sink = @highlight.TokenSink::new(Repair)
  let _ = tokenizer.tokenize_line(line, tokenizer.initial, sink)
  let view = line_tokens_from_engine_tokens(
    line,
    sink.tokens(),
    @services.language_id_codec,
  ).inflate()
  let classes : Array[(String, String)] = []
  for i in 0..<view.get_count() {
    let start = if i == 0 { 0 } else { view.get_end_offset(i - 1) }
    let text = line.clamped_view(start~, end=view.get_end_offset(i))
    if text.trim().length() > 0 {
      classes.push((text.to_owned(), view.get_class_name(i)))
    }
  }
  debug_inspect(
    classes,
    content=(
      #|[
      #|  ("pub", "mtk3"),
      #|  ("fn", "mtk3"),
      #|  ("f", "mtk10"),
      #|  ("(", "mtk8"),
      #|  ("x", "mtk4"),
      #|  (":", "mtk8"),
      #|  ("Int", "mtk9"),
      #|  (")", "mtk8"),
      #|  ("->", "mtk8"),
      #|  ("String", "mtk9"),
      #|  ("{", "mtk8"),
      #|  ("\"a", "mtk5"),
      #|  ("\\n", "mtk11"),
      #|  ("\"", "mtk5"),
      #|  ("}", "mtk8"),
      #|  ("// c", "mtk7"),
      #|]
    ),
  )
}
