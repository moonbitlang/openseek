///|
/// Fence language that turns a closed fenced block into an inline AST-addressed
/// partial file excerpt (`openseek-file view`).
pub const ViewFenceLanguage : String = "openseek-file view"

///|
/// Maximum surrounding context window (blocks, lines, or rows) on each side.
pub const MaxExcerptContext : Int32 = 4

///|
/// Option B coarse in-block highlight specification: either an exact phrase
/// (`focus: phrase`) or a start/end phrase span (`focus: start .. end`).
#derive(Eq, Debug)
pub(all) enum FocusSpec {
  Exact(String)
  Span(start~ : String, end~ : String)
}

///|
/// Parsed `openseek-file view` fence referencing a bounded partial slice of a
/// workspace file or session artifact (`artifact/<name>`).
#derive(Eq, Debug)
pub struct FileExcerptRef {
  file : WorkspaceFileRef
  start : String?
  end : String?
  focus : FocusSpec?
  context : Int32?
  caption : String?
}

///|
fn has_control_chars(value : String) -> Bool {
  for ch in value {
    let code = ch.to_int()
    if code < 0x20 || code == 0x7F {
      return true
    }
  }
  false
}

///|
/// Parse an Option B focus expression (`phrase` or `start_phrase .. end_phrase`).
pub fn parse_focus_spec(raw : String) -> FocusSpec? {
  let trimmed = raw.trim().to_owned()
  guard !trimmed.is_empty() && !has_control_chars(trimmed) else { return None }
  match trimmed.split_once(" .. ") {
    Some((left, right)) => {
      let s = left.trim().to_owned()
      let e = right.trim().to_owned()
      if s.is_empty() || e.is_empty() {
        None
      } else {
        Some(Span(start=s, end=e))
      }
    }
    None => Some(Exact(trimmed))
  }
}

///|
/// Format a `FocusSpec` back into its canonical text representation.
pub fn FocusSpec::to_text(self : FocusSpec) -> String {
  match self {
    Exact(phrase) => phrase
    Span(start~, end~) => "\{start} .. \{end}"
  }
}

///|
/// Parse a closed `openseek-file view` fenced block with flat `key: value` lines.
pub fn parse_view(
  info_string : String,
  body : String,
  closed~ : Bool,
) -> FileExcerptRef? {
  guard closed && info_string.trim().to_owned() == ViewFenceLanguage else {
    return None
  }
  let mut path : String? = None
  let mut start : String? = None
  let mut end : String? = None
  let mut focus : FocusSpec? = None
  let mut context : Int32? = None
  let mut caption : String? = None
  for raw_line in body.split("\n") {
    let line = raw_line.trim().to_owned()
    if line.is_empty() {
      continue
    }
    guard line.split_once(":") is Some((raw_key, raw_value)) else {
      return None
    }
    let key = raw_key.trim().to_owned().to_lower()
    let value = raw_value.trim().to_owned()
    guard !value.is_empty() && !has_control_chars(value) else { return None }
    match key {
      "path" => {
        guard path is None else { return None }
        path = Some(value)
      }
      "start" => {
        guard start is None else { return None }
        start = Some(value)
      }
      "end" => {
        guard end is None else { return None }
        end = Some(value)
      }
      "focus" => {
        guard focus is None && parse_focus_spec(value) is Some(spec) else {
          return None
        }
        focus = Some(spec)
      }
      "context" => {
        guard context is None else { return None }
        for ch in value {
          if ch < '0' || ch > '9' {
            return None
          }
        }
        let n = @string.parse_int(value) catch { _ => return None }
        guard n >= 0 else { return None }
        context = Some(
          if n > MaxExcerptContext {
            MaxExcerptContext
          } else {
            n
          },
        )
      }
      "caption" => {
        guard caption is None else { return None }
        caption = Some(value)
      }
      _ => return None
    }
  }
  guard path is Some(raw_path) &&
    parse(FenceLanguage, raw_path, closed=true) is Some(file) else {
    return None
  }
  Some({ file, start, end, focus, context, caption, })
}

///|
/// Deterministic structural key identifying this excerpt card for caching and
/// viewport observation without serializing JSON into DOM attributes.
pub fn FileExcerptRef::cache_key(self : FileExcerptRef) -> String {
  let f = self.focus.map(FocusSpec::to_text).unwrap_or("")
  let c = self.context.map(n => n.to_string()).unwrap_or("")
  "\{self.file.path}\u{0}\{self.start.unwrap_or("")}\u{0}\{self.end.unwrap_or("")}\u{0}\{f}\u{0}\{c}\u{0}\{self.caption.unwrap_or("")}"
}
