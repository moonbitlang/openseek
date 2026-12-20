///|
test "plain tokenizer counts UTF-16 code units and keeps pairs whole" {
  // 𐍈 (U+10348) is two UTF-16 code units; the identifier after it must
  // start at offset 4 and the pair must stay one token.
  let plain = @plain_tokenizer.plain_tokenizer()
  let sink = @highlight.TokenSink::new(Repair)
  let _ = plain.tokenize_line("a \u{10348}b", plain.initial, sink)
  debug_inspect(
    sink
    .tokens()
    .to_owned()
    .map(token => (token.start, token.end, token.tag.to_string())),
    content=(
      #|[(0, 1, "variable"), (2, 4, "punctuation"), (4, 5, "variable")]
    ),
  )
}
