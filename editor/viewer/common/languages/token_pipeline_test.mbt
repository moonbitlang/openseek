///|
/// Walks one JSON line through the engine tokenizer -> model encoder -> view-token
/// -> HTML pipeline. Each snapshot uses a list comprehension so the opaque
/// token stores are shown through the same public reads used by consumers.
test "JSON tokens flow from engine tokens to rendered HTML" {
  let source = "{ \"answer\": 42 }"
  guard @syntax_languages.create_tokenizer("json") is Some(tokenizer) else {
    fail("no json tokenizer")
  }
  let sink = @highlight.TokenSink::new(Abort)
  let end_state = tokenizer.tokenize_line(source, tokenizer.initial, sink)
  let engine_tokens = sink.tokens()
  // Stage 1: the engine emits highlighted spans and leaves whitespace as gaps.
  debug_inspect(
    (
      [
        for token in engine_tokens => {
          (
            source[token.start:token.end].to_owned(),
            token.start,
            token.end,
            token.tag.to_string(),
          )
        }
      ],
      end_state == tokenizer.initial,
    ),
    content=(
      #|(
      #|  [
      #|    ("{", 0, 1, "punctuation"),
      #|    ("\"answer\"", 2, 10, "property"),
      #|    (":", 10, 11, "punctuation"),
      #|    ("42", 12, 14, "number"),
      #|    ("}", 15, 16, "punctuation"),
      #|  ],
      #|  false,
      #|)
    ),
  )

  let line_tokens = @model.line_tokens_from_engine_tokens(
    source, engine_tokens, @services.language_id_codec,
  )
  // Stage 2: the model encoder fills gaps and assigns renderer class metadata.
  debug_inspect(
    [
      for i in 0..<line_tokens.get_count() => {
        let start = line_tokens.get_start_offset(i)
        let end = if i + 1 < line_tokens.get_count() {
          line_tokens.get_start_offset(i + 1)
        } else {
          source.length()
        }
        (
          source[start:end].to_owned(),
          start,
          end,
          @tokens.TokenMetadata::get_class_name(line_tokens.get_metadata(i)),
        )
      }
    ],
    content=(
      #|[
      #|  ("{", 0, 1, "mtk8"),
      #|  (" ", 1, 2, "mtk1"),
      #|  ("\"answer\"", 2, 10, "mtk4"),
      #|  (":", 10, 11, "mtk8"),
      #|  (" ", 11, 12, "mtk1"),
      #|  ("42", 12, 14, "mtk6"),
      #|  (" ", 14, 15, "mtk1"),
      #|  ("}", 15, 16, "mtk8"),
      #|]
    ),
  )

  let view_tokens = line_tokens.inflate()
  // Stage 3: renderers consume the full-or-sliced ViewLineTokens interface.
  debug_inspect(
    [
      for i in 0..<view_tokens.get_count() => {
        (
          view_tokens.get_token_text(i),
          view_tokens.get_end_offset(i),
          view_tokens.get_class_name(i),
        )
      }
    ],
    content=(
      #|[
      #|  ("{", 1, "mtk8"),
      #|  (" ", 2, "mtk1"),
      #|  ("\"answer\"", 10, "mtk4"),
      #|  (":", 11, "mtk8"),
      #|  (" ", 12, "mtk1"),
      #|  ("42", 14, "mtk6"),
      #|  (" ", 15, "mtk1"),
      #|  ("}", 16, "mtk8"),
      #|]
    ),
  )

  // Stage 4: the HTML renderer resolves token classes through the color map.
  inspect(
    @languages.tokenize_line_to_html(
      source,
      view_tokens,
      @model.default_token_color_map(),
      0,
      source.length(),
      4,
      true,
    ),
    content=(
      // language = htmlmixed
      #|<div><span style="color: var(--vscode-token-punctuation);">{</span><span style="color: var(--vscode-editor-foreground);"> </span><span style="color: var(--vscode-token-variable);">"answer"</span><span style="color: var(--vscode-token-punctuation);">:</span><span style="color: var(--vscode-editor-foreground);"> </span><span style="color: var(--vscode-token-number);">42</span><span style="color: var(--vscode-editor-foreground);"> </span><span style="color: var(--vscode-token-punctuation);">}</span></div>
    ),
  )
}

///|
/// Renders one JSON line through engine -> model encoder -> view tokens -> HTML.
fn json_line_to_html(source : String) -> String {
  guard @syntax_languages.create_tokenizer("json") is Some(tokenizer) else {
    abort("no json tokenizer")
  }
  let sink = @highlight.TokenSink::new(Abort)
  ignore(tokenizer.tokenize_line(source, tokenizer.initial, sink))
  let line_tokens = @model.line_tokens_from_engine_tokens(
    source,
    sink.tokens(),
    @services.language_id_codec,
  )
  @languages.tokenize_line_to_html(
    source,
    line_tokens.inflate(),
    @model.default_token_color_map(),
    0,
    source.length(),
    4,
    true,
  )
}

///|
test "tokenize_line_to_html keeps astral characters from the JSON pipeline" {
  let source = "{\"x\":\"😀\"}"
  assert_eq(source.length(), 10)
  inspect(
    json_line_to_html(source),
    content=(
      // language = htmlmixed
      #|<div><span style="color: var(--vscode-token-punctuation);">{</span><span style="color: var(--vscode-token-variable);">"x"</span><span style="color: var(--vscode-token-punctuation);">:</span><span style="color: var(--vscode-token-string);">"😀"</span><span style="color: var(--vscode-token-punctuation);">}</span></div>
    ),
  )
}

///|
test "tokenize_line_to_html counts a surrogate pair as two tab columns" {
  // `"` + 😀 reach column 3, so the tab pads to column 4 with one space.
  inspect(
    json_line_to_html("\"😀\tx\""),
    content=(
      // language = htmlmixed
      #|<div><span style="color: var(--vscode-token-string);">"😀</span><span style="color: var(--vscode-token-invalid);"> </span><span style="color: var(--vscode-token-string);">x"</span></div>
    ),
  )
}
