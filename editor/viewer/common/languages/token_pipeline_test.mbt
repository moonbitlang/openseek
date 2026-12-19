///|
/// Walks one JSON line through the public lexer -> model encoder -> view-token
/// -> HTML pipeline. Each snapshot uses a list comprehension so the opaque
/// token stores are shown through the same public reads used by consumers.
test "JSON tokens flow from lexer spans to rendered HTML" {
  let source = "{ \"answer\": 42 }"
  let tokenizer : &@syntax.LineTokenizer = @lang_json.JsonTokenizer()
  let (lexer_tokens, end_state) = tokenizer.tokenize_line(
    source,
    tokenizer.initial_state(),
  )
  // Stage 1: the lexer emits highlighted spans and leaves whitespace as gaps.
  debug_inspect(
    (
      [
        for token in lexer_tokens => {
          (
            source[token.start:token.end].to_owned(),
            token.start,
            token.end,
            token.tag,
          )
        }
      ],
      end_state,
    ),
    content=(
      #|(
      #|  [
      #|    ("{", 0, 1, Delimiter),
      #|    ("\"answer\"", 2, 10, String),
      #|    (":", 10, 11, Delimiter),
      #|    ("42", 12, 14, Number),
      #|    ("}", 15, 16, Delimiter),
      #|  ],
      #|  TokenizerState(""),
      #|)
    ),
  )

  let line_tokens = @model.line_tokens_from_lexer_tokens(
    source, lexer_tokens, @services.language_id_codec,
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
      #|  ("\"answer\"", 2, 10, "mtk5"),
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
      #|  ("\"answer\"", 10, "mtk5"),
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
      #|<div><span style="color: var(--vscode-token-punctuation);">{</span><span style="color: var(--vscode-editor-foreground);"> </span><span style="color: var(--vscode-token-string);">"answer"</span><span style="color: var(--vscode-token-punctuation);">:</span><span style="color: var(--vscode-editor-foreground);"> </span><span style="color: var(--vscode-token-number);">42</span><span style="color: var(--vscode-editor-foreground);"> </span><span style="color: var(--vscode-token-punctuation);">}</span></div>
    ),
  )
}

///|
/// Renders one JSON line through lexer -> model encoder -> view tokens -> HTML.
fn json_line_to_html(source : String) -> String {
  let tokenizer : &@syntax.LineTokenizer = @lang_json.JsonTokenizer()
  let (lexer_tokens, _) = tokenizer.tokenize_line(
    source,
    tokenizer.initial_state(),
  )
  let line_tokens = @model.line_tokens_from_lexer_tokens(
    source, lexer_tokens, @services.language_id_codec,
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
      #|<div><span style="color: var(--vscode-token-punctuation);">{</span><span style="color: var(--vscode-token-string);">"x"</span><span style="color: var(--vscode-token-punctuation);">:</span><span style="color: var(--vscode-token-string);">"😀"</span><span style="color: var(--vscode-token-punctuation);">}</span></div>
    ),
  )
}

///|
test "tokenize_line_to_html keeps lone surrogates from the JSON pipeline" {
  for code in [0xD800, 0xDBFF, 0xDC00, 0xDFFF] {
    let lone = Int32::unsafe_to_char(code).to_string()
    let html = json_line_to_html("{\"x\":\"\{lone}\"}")
    assert_true(html.contains("\"\{lone}\"</span>"))
    assert_eq(
      html.length(),
      json_line_to_html("{\"x\":\"a\"}").length(),
      msg="code unit \{code} must render as exactly one unit",
    )
  }
}

///|
test "tokenize_line_to_string keeps a surrogate pair split across tokens" {
  let pair = "\u{10000}"
  let metadata = @tokens.LineTokens::default_token_metadata().to_uint()
  let html = @languages.tokenize_line_to_string(
    pair,
    @services.language_id_codec,
    [0U, metadata, 1U, metadata],
  )
  let high = Int32::unsafe_to_char(0xD800).to_string()
  let low = Int32::unsafe_to_char(0xDC00).to_string()
  assert_eq(
    html,
    "<span class=\"mtk1\">\{high}</span><span class=\"mtk1\">\{low}</span>",
  )
}
