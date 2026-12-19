///|
test "shared tokenized code override emits editor classes and threads active language" {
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
  // MoonBit keyword in the editor's MoonBit language.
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
test "code blocks read ahead only within their own lines" {
  // A setext underline inside the block makes the line above a heading; the
  // last line has nothing after it inside the block.
  let rendered = render_markdown(
    (
      #|```md
      #|Title
      #|=====
      #|Plain
      #|```
    ),
    code_block_renderer=render_tokenized_code_block,
  )
  assert_true(rendered.has_code_block)
  debug_inspect(
    rendered.html,
    content=(
      #|"<div class=\"monaco-tokenized-source\"><span class=\"mtk3\">Title</span><br/><span class=\"mtk3\">=====</span><br/><span class=\"mtk1\">Plain</span><br/><span class=\"mtk1\"></span></div>"
    ),
  )
}

///|
test "a host-registered tokenizer highlights its fences" {
  let fence =
    #|```markdown-fence-host-language
    #|let answer = 42
    #|```
  let before = render_markdown(
    fence,
    code_block_renderer=render_tokenized_code_block,
  )
  assert_false(before.html.contains("class=\"mtk3\""))
  let registration = @syntax.tokenization_registry.register(
    "markdown-fence-host-language", @plain_tokenizer.plain_tokenizer,
  )
  defer registration.dispose()
  let after = render_markdown(
    fence,
    code_block_renderer=render_tokenized_code_block,
  )
  assert_true(after.html.contains("class=\"mtk3\""))
}
