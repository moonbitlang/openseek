///| Encodes the highlighting engine's per-line tokens into Monaco's faithful
/// `LineTokens`, the `TokenizerSyntaxTokenBackend` role of turning
/// `ITokenizationSupport` output into the binary token store. The engine
/// produces line-local tokens and never learns about the store.
///
/// A token segment is emitted per engine token (clamped to the line), with
/// inter-token gaps and trailing text filled by a default-metadata token
/// (Monaco tokens cover the whole line). A tag's color/type becomes a packed
/// metadata word (`tag_to_metadata`).

///|
/// Converts even slots from token starts to exclusive token ends exactly once.
/// The final token ends at the raw UTF-16 line length.
fn start_offsets_to_end_offsets(
  words : Array[UInt32],
  line_length : Int32,
) -> Unit {
  if words.length() < 2 {
    return
  }
  let count = words.length() >> 1
  for i in 0..<count {
    let end_offset = if i + 1 < count {
      words[(i + 1) << 1]
    } else {
      line_length.reinterpret_as_uint()
    }
    words[i << 1] = end_offset
  }
}

///|
/// The metadata word for gap / trailing / blank segments: the default
/// foreground tagged with the model's `language_id`. Equals `LineTokens::default_token_metadata`
/// for the fields the renderer reads (foreground + font style) and, at
/// `language_id = 0`, in the language field too.
fn gap_metadata(language_id : Int32) -> UInt32 {
  pack_token_metadata(
    foreground=@common_tokens.COLOR_ID_DEFAULT_FOREGROUND,
    standard_token_type=@common_tokens.STANDARD_TOKEN_TYPE_OTHER,
    font_style=@common_tokens.FONT_STYLE_NONE,
    language_id~,
  )
}

///|
/// Builds the faithful `LineTokens` for one model line from the shared
/// highlighting engine's tokens (`bobzhang/codemirror-lang/syntax`). Tokens are
/// line-local UTF-16 ranges; gaps between them render as plain text with the
/// model's `language_id`, which must fit the 8-bit metadata field (0..=255).
/// Empty or out-of-range tokens are dropped.
pub fn line_tokens_from_engine_tokens(
  line_text : String,
  tokens : ArrayView[@highlight.Token],
  decoder : @services.LanguageIdCodec,
  language_id~ : Int32 = 0,
) -> @common_tokens.LineTokens {
  let words = encode_raw_start_offsets(tokens, line_text.length(), language_id~)
  start_offsets_to_end_offsets(words, line_text.length())
  LineTokens(words, line_text, decoder)
}

///|
/// Encodes engine tokens as Monaco's raw start-offset word pairs, clamping
/// each token to the line. A gap is emitted only before a token that is still
/// non-empty after clamping, so the only zero-length segment is the single
/// default token of an empty line. This is the
/// production adapter path; it does not construct an end-offset `LineTokens`
/// before `safe_tokenize` performs the single conversion.
fn encode_raw_start_offsets(
  tokens : ArrayView[@highlight.Token],
  line_length : Int32,
  language_id~ : Int32 = 0,
) -> Array[UInt32] {
  let words : Array[UInt32] = []
  let cursor = for token in tokens; cursor = 0 {
    let start = token.start.max(cursor).min(line_length)
    let end = token.end.max(start).min(line_length)
    if start < end {
      if cursor < start {
        words.push(cursor.reinterpret_as_uint())
        words.push(gap_metadata(language_id))
      }
      words.push(start.reinterpret_as_uint())
      words.push(tag_to_metadata(token.tag, language_id~))
      continue end
    }
  } nobreak {
    cursor
  }
  if cursor < line_length || words.is_empty() {
    words.push(cursor.reinterpret_as_uint())
    words.push(gap_metadata(language_id))
  }
  words
}
