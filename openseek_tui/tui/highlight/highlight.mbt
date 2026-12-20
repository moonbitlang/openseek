// Syntax highlighting for terminal output, on the shared highlighting engine
// (`bobzhang/codemirror-lang`). The engine splits a line into tagged spans;
// this package draws each tag in one of the 16 basic terminal colours, so the
// highlighting follows the user's terminal palette (light or dark) instead of
// fixing RGB values that suit only one background.

///|
/// The languages the TUI highlights, with every alias the engine gives them.
/// The same set as the editor's: MoonBit, the Moon configuration files,
/// JavaScript with its TypeScript and JSON dialects, Markdown, CSS with SCSS
/// and Less, HTML with its embedded scripts and styles, SQL, TOML and YAML.
let registry : @syntax.Registry = @syntax.Registry::new(
  [
    ..@syntax/moonbit.languages(),
    ..@syntax/moon_config.languages(),
    ..@syntax/javascript.languages(),
    ..@syntax/markdown.languages(),
    ..@syntax/css.languages(),
    ..@syntax/htmlmixed.languages(),
    ..@syntax/sql.languages(),
    ..@syntax/toml.languages(),
    ..@syntax/yaml.languages(),
  ],
) catch {
  clash => abort("TUI highlighting languages clash: \{clash}")
}

///|
/// Keywords, and the tag names of markup languages.
let keyword : @style.Style = Style(foreground=Basic(Magenta))

///|
/// Headings of markup languages (and TOML table headers): the keyword colour
/// in bold, so a heading reads as a heading and not as one more coloured word.
/// A terminal set to draw bold text in bright colours shows it in its bright
/// magenta instead.
let heading : @style.Style = Style(foreground=Basic(Magenta), bold=true)

///|
/// Strings, and inserted lines of a diff.
let string : @style.Style = Style(foreground=Basic(Green))

///|
/// Numbers and the other literal constants (`true`, `null`, a `const`).
let literal : @style.Style = Style(foreground=Basic(Yellow))

///|
/// Comments and quotes, in the same bright black the TUI uses for dim text.
let comment : @style.Style = Style(foreground=Basic(BrightBlack))

///|
/// Types, annotations and escape sequences.
let type_ : @style.Style = Style(foreground=Basic(Cyan))

///|
/// Functions and links.
let function : @style.Style = Style(foreground=Basic(Blue))

///|
/// Regular expressions, invalid input and deleted lines of a diff.
let error : @style.Style = Style(foreground=Basic(Red))

///|
/// The terminal style for an engine tag.
///
/// Only the 16 basic colours are used, and never black or white, so every
/// colour is one the terminal's theme chose to be readable on its own
/// background. Identifiers, properties, operators and punctuation keep the
/// terminal's default foreground: they make up most of a line, and leaving
/// them plain is what lets the coloured tokens stand out.
///
/// Markup emphasis keeps the default foreground too and is set apart by bold
/// and italic instead: strong text (`**strong**`) is bold and emphasised text
/// (`*emphasis*`) italic, markers included, as the engine tags them.
pub fn tag_style(tag : @syntax.Tag) -> @style.Style {
  match tag.token_type() {
    Keyword | Tag => keyword
    Heading => heading
    String | Inserted => string
    Number => literal
    Variable if tag.has(Readonly) => literal
    Comment | Quote => comment
    Type | Meta | Escape => type_
    Function => function
    Link => Style(foreground=Basic(Blue), underline=true)
    Regexp | Invalid | Deleted => error
    Variable | Property | Attribute | Operator | Punctuation => @style.default
    Strong => Style(bold=true)
    Emphasis => Style(italic=true)
  }
}

///|
/// A run of text and the style it is drawn with.
#derive(Eq, Debug)
pub(all) struct Segment {
  text : String
  style : @style.Style
}

///|
/// The engine language for a file path, chosen from its file name or
/// extension, or `None` when the TUI does not highlight that kind of file.
///
/// `moon.mod`, `moon.pkg` and `moon.work` are the Moon configuration
/// language; a `.mbt.md` file is Markdown, whose fenced MoonBit blocks the
/// engine highlights as MoonBit.
pub fn language_for_path(path : StringView) -> String? {
  let slash = match (path.rev_find("/"), path.rev_find("\\")) {
    (Some(a), Some(b)) => a.max(b) + 1
    (Some(a), None) | (None, Some(a)) => a + 1
    (None, None) => 0
  }
  let name = path[slash:].to_lower()
  match name {
    "moon.mod" | "moon.pkg" | "moon.work" => return Some("moon_config")
    _ => ()
  }
  guard name.rev_find(".") is Some(dot) else { return None }
  let language = match name[dot + 1:] {
    "mbt" | "mbti" | "mbtx" => "moonbit"
    "js" | "mjs" | "cjs" => "javascript"
    "ts" | "mts" | "cts" => "typescript"
    "json" | "jsonl" | "ndjson" => "json"
    "jsonc" | "json5" => "jsonc"
    "md" | "markdown" => "markdown"
    "css" => "css"
    "scss" => "scss"
    "less" => "less"
    "html" | "htm" => "htmlmixed"
    "sql" => "sql"
    "toml" => "toml"
    "yaml" | "yml" => "yaml"
    _ => return None
  }
  Some(language)
}

///|
/// Highlight consecutive lines of a file in `language`, an engine language
/// name or alias (as `language_for_path` returns), or `None` when the TUI does
/// not highlight that language. Each line, without its line ending, becomes
/// segments that cover it in order: text no token covers keeps the default
/// style, and adjacent text of the same style forms one segment.
///
/// The first line is read as if it began the file, and the tokenizer's state
/// carries from each line to the next, so a construct that spans lines (a
/// block comment, a multi-line string) stays coloured on every line it
/// covers. Pass only lines that follow one another in the file.
pub fn highlight_lines(
  language : String,
  lines : ArrayView[StringView],
) -> Array[Array[Segment]]? {
  guard registry.tokenizer(language) is Some(tokenizer) else { return None }
  let (tokens, _) = tokenizer.tokenize_lines(lines, Repair)
  Some([ for index, line in lines => segments(line, tokens[index]) ])
}

///|
/// The segments of `line` drawn from its `tokens`.
fn segments(line : StringView, tokens : Array[@syntax.Token]) -> Array[Segment] {
  // Runs of one style, as `(start, end, style)`: text is copied out once per
  // run, so a long line of many default-styled tokens stays linear.
  let runs : Array[(Int32, Int32, @style.Style)] = []
  fn add(start : Int32, end : Int32, style : @style.Style) {
    guard start < end else { return }
    match runs.last() {
      Some((first, _, last)) if last == style =>
        runs[runs.length() - 1] = (first, end, style)
      _ => runs.push((start, end, style))
    }
  }

  let mut at = 0
  for token in tokens {
    // Tokens come in order and within the line; clamping keeps a token that
    // broke either promise from repeating or dropping text. A token may also
    // end between the halves of a surrogate pair (an escape before an emoji);
    // the character then goes to the earlier token.
    let start = char_boundary(
      line,
      token.start.clamp(min=at, max=line.length()),
    )
    let end = char_boundary(line, token.end.clamp(min=start, max=line.length()))
    add(at, start, @style.default)
    add(start, end, tag_style(token.tag))
    at = end
  }
  add(at, line.length(), @style.default)
  [
    for run in runs => { text: line[run.0:run.1].to_owned(), style: run.2, }
  ]
}

///|
/// `offset` moved past the low half of a surrogate pair when it falls between
/// the pair's halves, so slicing at it keeps the character whole.
fn char_boundary(line : StringView, offset : Int32) -> Int32 {
  if offset > 0 &&
    offset < line.length() &&
    line[offset - 1].to_int() is (0xD800..<=0xDBFF) &&
    line[offset].to_int() is (0xDC00..<=0xDFFF) {
    offset + 1
  } else {
    offset
  }
}
