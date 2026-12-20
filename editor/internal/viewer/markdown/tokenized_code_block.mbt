///|
/// Shared synchronous fenced-code override for editor-owned Markdown
/// consumers. Language selection follows the fenced info token first and the
/// caller's active model language second, resolved through the host's
/// registered tokenizers and then the editor's highlighting languages; output uses the existing editor token classes and
/// falls back to default-metadata spans when the language is not highlighted.
pub fn render_tokenized_code_block(
  code_block : MarkdownCodeBlock,
  active_language_id : String?,
) -> String {
  let language_id = markdown_code_language(code_block, active_language_id)
  let codec = @services.language_id_codec
  let lines = @common.split_lines(code_block.code)
  let tokens = markdown_code_line_tokens(language_id, lines, codec)
  let result = StringBuilder()
  result.write_string("<div class=\"monaco-tokenized-source\">")
  for line_index, line in lines {
    if line_index > 0 {
      result.write_string("<br/>")
    }
    result.write_string(
      @languages.tokenize_line_to_string(line, codec, tokens[line_index]),
    )
  }
  result.write_string("</div>")
  result.to_string()
}

///|
/// Renders exactly the projected code lines, retaining tokenization state
/// between lines. The callback wraps each line's escaped token HTML together
/// with its source facts; no synthetic trailing line is produced.
pub fn render_tokenized_code_lines(
  code_block : MarkdownCodeBlock,
  active_language_id : String?,
  render_line : (Int32, MarkdownCodeLine, String) -> String,
) -> String {
  let language_id = markdown_code_language(code_block, active_language_id)
  let codec = @services.language_id_codec
  let lines = code_block.code_lines.map(line => line.displayed_text)
  let tokens = markdown_code_line_tokens(language_id, lines, codec)
  let result = StringBuilder()
  result.write_string("<div class=\"monaco-tokenized-source\">")
  for line_index, line in code_block.code_lines {
    if line_index > 0 {
      result.write_string("<br/>")
    }
    let html = @languages.tokenize_line_to_string(
      line.displayed_text,
      codec,
      tokens[line_index],
    )
    result.write_string(render_line(line_index, line, html))
  }
  result.write_string("</div>")
  result.to_string()
}

///|
/// Raw start-offset token words for each line of one code block, with state
/// threaded from line to line and read-ahead limited to the block's own
/// lines. The tokenizer a host registered for the language wins, so fences
/// match the models it highlights; otherwise the editor's highlighting
/// languages resolve the name, aliases included. A language neither knows
/// yields one default token per line.
fn markdown_code_line_tokens(
  language_id : String,
  lines : Array[String],
  codec : @services.LanguageIdCodec,
) -> Array[Array[UInt32]] {
  let encoded_language_id = codec.register(language_id)
  let tokenizer = match
    @syntax.tokenization_registry.create_tokenizer(language_id) {
    Some(tokenizer) => Some(tokenizer)
    None => @syntax_languages.create_tokenizer(language_id)
  }
  let current = Ref(0)
  let sink = @highlight.TokenSink::new(Repair, next_line=k => {
    if k < 1 || k >= lines.length() - current.val {
      None
    } else {
      Some(lines[current.val + k])
    }
  })
  let mut state = tokenizer.map(tokenizer => tokenizer.initial)
  lines.mapi((line_index, line) => {
    current.val = line_index
    sink.clear()
    if tokenizer is Some(tokenizer) && state is Some(start) {
      state = Some(tokenizer.tokenize_line(line, start, sink))
    }
    let line_tokens = @model.line_tokens_from_engine_tokens(
      line,
      sink.tokens(),
      codec,
      language_id=encoded_language_id,
    )
    let pairs : Array[UInt32] = []
    for index in 0..<line_tokens.get_count() {
      pairs.push(line_tokens.get_start_offset(index).reinterpret_as_uint())
      pairs.push(line_tokens.get_metadata(index).to_uint())
    }
    pairs
  })
}

///|
fn markdown_code_language(
  code_block : MarkdownCodeBlock,
  active_language_id : String?,
) -> String {
  match code_block.language_id.unwrap_or(active_language_id.unwrap_or("")) {
    "mbt" | "mbtx" => "moonbit"
    "js" => "javascript"
    "ts" => "typescript"
    language => language
  }
}
