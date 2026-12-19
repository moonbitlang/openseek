///|
fn register_shared_markdown_test_tokenizer() -> Unit {
  @syntax.tokenization_registry.register(
    "moonbit",
    @plain_tokenizer.PlainTokenizer(),
  )
  |> ignore
}

///|
test "shared tokenized code override emits editor classes and threads active language" {
  register_shared_markdown_test_tokenizer()
  let fenced = render_markdown(
    (
      #|```mbt
      #|let answer = 42
      #|```
    ),
    language_id="plaintext",
    code_block_renderer=render_tokenized_code_block,
  )
  assert_true(fenced.has_code_block)
  assert_true(fenced.html.contains("monaco-tokenized-source"))
  assert_true(fenced.html.contains("class=\"mtk3\""))

  let active = render_markdown(
    (
      #|```
      #|fn active() -> Unit {}
      #|```
    ),
    language_id="moonbit",
    code_block_renderer=render_tokenized_code_block,
  )
  assert_true(active.html.contains("monaco-tokenized-source"))
  assert_true(active.html.contains("class=\"mtk3\""))
}

///|
test "mbtx fences share the moonbit tokenizer with mbt fences" {
  register_shared_markdown_test_tokenizer()
  let mbt = render_markdown(
    (
      #|```mbt
      #|let answer = 42
      #|```
    ),
    code_block_renderer=render_tokenized_code_block,
  )
  let mbtx = render_markdown(
    (
      #|```mbtx
      #|let answer = 42
      #|```
    ),
    code_block_renderer=render_tokenized_code_block,
  )
  assert_true(mbtx.has_code_block)
  assert_true(mbtx.html.contains("monaco-tokenized-source"))
  assert_true(mbtx.html.contains("class=\"mtk3\""))
  // Same program text, same tokenizer: an mbtx fence is an mbt fence, and
  // the only extra construct mbtx adds — its `import` block — is already a
  // MoonBit keyword in that shared tokenizer.
  assert_eq(mbtx.html, mbt.html)
}

///|
test "shared tokenized code override keeps unknown-language source as safe default tokens" {
  let rendered = render_markdown(
    (
      #|```unknown
      #|not really code
      #|```
    ),
    code_block_renderer=render_tokenized_code_block,
  )
  assert_true(rendered.has_code_block)
  assert_true(rendered.html.contains("monaco-tokenized-source"))
  assert_true(rendered.html.contains("class=\"mtk1\""))
  assert_true(rendered.html.contains("not really code"))
}

///|
test "fences past the language-id limit keep plain styling" {
  // Each distinct fence name registers a language id. Push the shared codec
  // past its 8-bit limit: an unbounded id 2048 would set the italic bit on
  // every gap token.
  for index in 0..<2100 {
    @services.language_id_codec.register("overflow-fence-\{index}") |> ignore
  }
  let rendered = render_markdown(
    (
      #|```overflow-fence-late
      #|plain text after overflow
      #|```
    ),
    code_block_renderer=render_tokenized_code_block,
  )
  assert_eq(
    @services.language_id_codec.encode_language_id("overflow-fence-late"),
    0,
  )
  assert_true(rendered.html.contains("class=\"mtk1\""))
  assert_false(rendered.html.contains("mtki"))
  assert_false(rendered.html.contains("mtkb"))
}
