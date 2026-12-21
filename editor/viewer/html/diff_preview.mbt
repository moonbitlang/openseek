///|
/// One physical source line in a recorded patch. Coordinates belong to the
/// caller and may be absent. Gap separates excerpts whose lexical context is
/// unknown; it resets both tokenizers without inventing source or coordinates.
pub(all) enum DiffLine {
  Context(String, old_line~ : Int32?, new_line~ : Int32?)
  Added(String, line~ : Int32?)
  Removed(String, line~ : Int32?)
  Gap
}

///|
/// The two sides of a patch. Context rows belong to both.
priv enum DiffSide {
  Original
  Modified
}

///|
/// Whether a row's source is part of `side`'s file.
fn DiffLine::on_side(self : DiffLine, side : DiffSide) -> Bool {
  match (self, side) {
    (Context(_, ..), _) => true
    (Removed(_, ..), Original) | (Added(_, ..), Modified) => true
    _ => false
  }
}

///|
/// Row source text, for the rows that have any.
fn DiffLine::source(self : DiffLine) -> String? {
  match self {
    Context(source, ..) | Added(source, ..) | Removed(source, ..) =>
      Some(source)
    Gap => None
  }
}

///|
priv struct DiffSyntax {
  tokenizer : @highlight.Tokenizer
  sink : @highlight.TokenSink
  /// The row being tokenized and the side whose file it is read as; the
  /// sink's read-ahead follows it.
  position : Ref[(Int32, DiffSide)]
  mut original : @highlight.TokenizerState
  mut modified : @highlight.TokenizerState
}

///|
fn DiffSyntax::new(
  tokenizer : @highlight.Tokenizer,
  lines : Array[DiffLine],
) -> DiffSyntax {
  let position = Ref((0, Modified))
  let sink = @highlight.TokenSink::new(Repair, next_line=k => {
    let (row, side) = position.val
    following_line(lines, row, side, k)
  })
  {
    tokenizer,
    sink,
    position,
    original: tokenizer.initial,
    modified: tokenizer.initial,
  }
}

///|
/// The `k`th line after `row` in `side`'s file, stopping at a Gap: what lies
/// beyond an omitted region is unknown.
fn following_line(
  lines : Array[DiffLine],
  row : Int32,
  side : DiffSide,
  k : Int32,
) -> StringView? {
  guard k >= 1 else { return None }
  let mut remaining = k
  for next in (row + 1)..<lines.length() {
    let line = lines[next]
    if line is Gap {
      return None
    }
    if line.on_side(side) {
      remaining -= 1
      if remaining == 0 {
        return line.source().map(source => source[:])
      }
    }
  }
  None
}

///|
/// Tokenizes row `row` as a line of `side`'s file, advancing that side.
fn DiffSyntax::advance(
  self : DiffSyntax,
  row : Int32,
  side : DiffSide,
  source : String,
) -> Unit {
  self.position.val = (row, side)
  self.sink.clear()
  match side {
    Original =>
      self.original = self.tokenizer.tokenize_line(
        source,
        self.original,
        self.sink,
      )
    Modified =>
      self.modified = self.tokenizer.tokenize_line(
        source,
        self.modified,
        self.sink,
      )
  }
}

///|
/// Each side advances independently: a removed multiline comment must not
/// color its replacement. Context is displayed as a line of the modified file.
fn DiffSyntax::render(
  self : DiffSyntax,
  row : Int32,
  line : DiffLine,
  source : String,
) -> @rhtml.Html {
  if line is Gap {
    self.original = self.tokenizer.initial
    self.modified = self.tokenizer.initial
    return @rhtml.text(source)
  }
  if line.on_side(Original) {
    self.advance(row, Original, source)
  }
  if line.on_side(Modified) {
    self.advance(row, Modified, source)
  }
  // The sink now holds the displayed side's tokens: modified for context and
  // added rows, original for removed rows.
  let tokens = @model.line_tokens_from_engine_tokens(
    source,
    self.sink.tokens(),
    @services.language_id_codec,
  ).inflate()
  let spans : Array[@rhtml.Html] = []
  let mut start = 0
  for index in 0..<tokens.get_count() {
    let end = tokens.get_end_offset(index)
    if start < end {
      spans.push(
        @rhtml.span(
          class=tokens.get_class_name(index),
          source[start:end].to_owned(),
        ),
      )
    }
    start = end
  }
  @rhtml.fragment(spans)
}

///|
/// Accepts already ordered patch rows, not files to compare. A caller-supplied
/// tokenizer (see `@syntax_languages`; each preview needs its own) enables
/// highlighting, with each side reading ahead only within its own rows up to
/// the next Gap; omission preserves escaped plain text. Rows must contain one line each. Callers bound large previews and use
/// Gap for omitted source; this component never silently truncates a snapshot.
///
/// Reuse the returned HTML during unrelated host renders to avoid repeating
/// tokenization. Load `viewer/html/diff_preview.css` and the editor token
/// stylesheet inside the host's editor theme. Titlebars and file actions stay
/// outside this scroll surface and remain the caller's responsibility.
/// The required label names the focusable region; hosts localize it and include
/// file/range context so multiple previews can be distinguished.
pub fn diff_preview(
  lines : Array[DiffLine],
  label~ : String,
  tokenizer? : @highlight.Tokenizer,
) -> @rhtml.Html {
  let syntax = tokenizer.map(tokenizer => DiffSyntax::new(tokenizer, lines))
  let rows : Array[@rhtml.Html] = []
  for row, line in lines {
    // One coordinate column leaves more room for source. Context follows the
    // modified file, falling back to its original coordinate when unknown.
    let (source, number, sign, kind) = match line {
      Context(source, old_line~, new_line~) =>
        (
          source,
          if new_line is Some(_) {
            new_line
          } else {
            old_line
          },
          " ",
          "context",
        )
      Added(source, line~) => (source, line, "+", "added")
      Removed(source, line~) => (source, line, "−", "removed")
      Gap => ("…", None, " ", "gap")
    }
    let code = if syntax is Some(syntax) {
      syntax.render(row, line, source)
    } else {
      @rhtml.text(source)
    }
    rows.push(
      @rhtml.div(class="editor-diff-row \{kind}", [
        // One sticky element owns all gutter cells and an opaque background.
        // Their shared grid tracks stay aligned even across absent coordinates.
        @rhtml.span(class="editor-diff-gutter", [
          @rhtml.span(
            class="editor-diff-number",
            number.map(n => n.to_string()).unwrap_or(""),
          ),
          @rhtml.span(class="editor-diff-sign", sign),
        ]),
        @rhtml.code(class="editor-diff-source", [code]),
      ]),
    )
  }
  @rhtml.div(
    class="editor-diff-preview",
    attrs=@rhtml.Attrs::build().role("region").aria_label(label).tabindex(0),
    rows,
  )
}
