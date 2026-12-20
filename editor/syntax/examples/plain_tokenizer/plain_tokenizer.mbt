///|
/// A small stateless engine tokenizer for examples and tests, with simple
/// MoonBit-ish lexical classes. It is not installed automatically when a
/// language has no registered tokenizer. Each call returns a fresh tokenizer,
/// so it can be registered directly as a tokenizer factory.
pub fn plain_tokenizer() -> @highlight.Tokenizer {
  @highlight.Mode::new("plain", initial=(), tokenize_line=tokenize_plain_line).tokenizer()
}

///|
/// Tokenizes one line; the state is unit because nothing spans lines.
fn tokenize_plain_line(
  line_text : StringView,
  state : Unit,
  sink : @highlight.TokenSink,
) -> Unit {
  for offset = 0; offset < line_text.length(); {
    let unit = line_text[offset].to_int()
    if is_space(unit) {
      continue offset + 1
    } else if unit == '/' &&
      offset + 1 < line_text.length() &&
      line_text[offset + 1].to_int() == '/' {
      sink.push(offset, line_text.length(), @highlight.Tag::new(Comment))
      continue line_text.length()
    } else if unit == '"' {
      let start = offset
      let end = consume_string(line_text, offset)
      sink.push(start, end, @highlight.Tag::new(String))
      continue end
    } else if is_digit(unit) {
      let start = offset
      let end = consume_while(line_text, offset, is_digit)
      sink.push(start, end, @highlight.Tag::new(Number))
      continue end
    } else if is_ident_start(unit) {
      let start = offset
      let end = consume_while(line_text, offset, is_ident_continue)
      sink.push(
        start,
        end,
        @highlight.Tag::new(
          if is_keyword(line_text[start:end]) {
            Keyword
          } else {
            Variable
          },
        ),
      )
      continue end
    } else {
      // A surrogate pair is one punctuation token: token boundaries must
      // stay on whole characters or downstream text slicing panics.
      let start = offset
      let end = if @base_common.is_high_surrogate(unit) &&
        offset + 1 < line_text.length() &&
        @base_common.is_low_surrogate(line_text[offset + 1].to_int()) {
        offset + 2
      } else {
        offset + 1
      }
      sink.push(start, end, @highlight.Tag::new(Punctuation))
      continue end
    }
  }
  state
}

///|
fn consume_string(text : StringView, offset : Int32) -> Int32 {
  for at = offset + 1, escaped = false; at < text.length(); {
    let unit = text[at].to_int()
    if escaped {
      continue at + 1, false
    } else if unit == '\\' {
      continue at + 1, true
    } else if unit == '"' {
      break at + 1
    }
    continue at + 1, false
  } nobreak {
    at
  }
}

///|
fn consume_while(
  text : StringView,
  offset : Int32,
  pred : (Int32) -> Bool,
) -> Int32 {
  for at = offset; at < text.length() && pred(text[at].to_int()); {
    continue at + 1
  } nobreak {
    at
  }
}

///|
fn is_space(unit : Int32) -> Bool {
  unit is ('\t' | '\n' | '\r' | ' ')
}

///|
fn is_digit(unit : Int32) -> Bool {
  unit is ('0'..<='9')
}

///|
fn is_ident_start(unit : Int32) -> Bool {
  unit is ('A'..<='Z' | 'a'..<='z' | '_')
}

///|
fn is_ident_continue(unit : Int32) -> Bool {
  is_ident_start(unit) || is_digit(unit)
}

///|
fn is_keyword(text : StringView) -> Bool {
  text
  is ("fn"
  | "let"
  | "pub"
  | "struct"
  | "enum"
  | "match"
  | "if"
  | "else"
  | "while"
  | "for"
  | "return"
  | "test"
  | "import")
}
