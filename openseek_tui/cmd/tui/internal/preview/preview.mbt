// Transcript previews of long text: tool output, thinking, summaries. A
// preview keeps the head and tail of the text and elides the middle; a file
// body that the `read` tool returned also has its source coloured by language.

///|
/// Split `source` into trimmed display lines: drop surrounding blank space, then
/// split on `\n` and strip the trailing `\r` of a CRLF line ending so it does
/// not become an extra blank row when the transcript re-splits the detail text.
pub fn split_output_lines(source : String) -> Array[String] {
  let trimmed = source.trim()
  if trimmed.is_empty() {
    return []
  }
  [
    for line in trimmed.split("\n") => line.trim_end(chars="\r").to_owned()
  ]
}

///|
/// One row of a compacted preview.
priv enum Row {
  /// The line at this index of the source lines.
  Line(Int32)
  /// The marker standing for this many elided lines.
  Gap(Int32)
}

///|
/// The rows that preview `count` lines in at most `limit` rows: every line
/// when they fit, else the head and tail around one gap marker.
fn compact_rows(count : Int32, limit : Int32) -> Array[Row] {
  if count <= limit {
    return [ for index in 0..<count => Line(index) ]
  }
  if limit <= 1 {
    return [Gap(count)]
  }
  let head = limit / 2
  let tail = limit - head - 1
  [
    ..[
      for index in 0..<head => Line(index)
    ],
    Gap(count - head - tail),
    ..[
      for index in (count - tail)..<count => Line(index)
    ],
  ]
}

///|
/// The text of a gap marker standing for `omitted` lines.
fn gap_text(omitted : Int32) -> String {
  "... +\{omitted} lines"
}

///|
/// Preview `source` in at most `limit` lines: all of its lines when they fit,
/// else its head and tail around a `... +N lines` marker.
pub fn compact_lines(source : String, limit : Int32) -> Array[String] {
  let lines = split_output_lines(source)
  [
    for row in compact_rows(lines.length(), limit) => {
      match row {
        Line(index) => lines[index]
        Gap(omitted) => gap_text(omitted)
      }
    }
  ]
}

///|
/// What a source line of a tool result is.
priv enum Role {
  /// Plain output, shown dimmed.
  Plain
  /// A numbered row of the file body in section `section` (the index of its
  /// heading line), in `language`. Its gutter ends at the `|` at `bar`.
  Source(section~ : Int32, language~ : String, bar~ : Int32)
}

///|
/// The path of a `read` result's file heading, `=== "path" ===`, whose path
/// is a JSON string, or `None` when `line` is not one.
fn file_heading(line : String) -> String? {
  guard line.strip_prefix("=== ") is Some(rest) &&
    rest.strip_suffix(" ===") is Some(quoted) else {
    return None
  }
  let json = @json.parse(quoted) catch { _ => return None }
  match json {
    String(path) => Some(path)
    _ => None
  }
}

///|
/// The offset of the `|` that ends the gutter of a numbered `read` row,
/// `  12 |source`: a line number padded with spaces. `None` when `line` is
/// not a numbered row.
fn numbered_row_bar(line : String) -> Int32? {
  guard line.find("|") is Some(bar) else { return None }
  let gutter = line[:bar]
  guard gutter.trim().length() > 0 &&
    gutter.trim().iter().all(char => char is ('0'..<='9')) &&
    gutter.iter().all(char => char is (' ' | '0'..<='9')) else {
    return None
  }
  Some(bar)
}

///|
/// Whether `line` is the status line that closes a `read` result's file body.
fn is_status(line : String) -> Bool {
  line.has_prefix("<system>") && line.has_suffix("</system>")
}

///|
/// The role of each line of a tool result. A `read` result prints, for each
/// file, a `=== "path" ===` heading, the file's numbered rows and a
/// `<system>…</system>` status line. The rows of a section that has all three
/// parts and a path of a language the TUI highlights are `Source`; every
/// other line, and any output that merely resembles a section, is `Plain`.
fn roles(lines : Array[String]) -> Array[Role] {
  let roles = Array::make(lines.length(), Plain)
  let mut index = 0
  while index < lines.length() {
    let heading = index
    index += 1
    guard file_heading(lines[heading]) is Some(path) else { continue }
    let bars : Array[Int32] = []
    while index < lines.length() && numbered_row_bar(lines[index]) is Some(bar) {
      bars.push(bar)
      index += 1
    }
    guard !bars.is_empty() &&
      index < lines.length() &&
      is_status(lines[index]) &&
      @highlight.language_for_path(path) is Some(language) else {
      continue
    }
    for offset, bar in bars {
      roles[heading + 1 + offset] = Source(section=heading, language~, bar~)
    }
  }
  roles
}

///|
/// Preview a tool result in at most `limit` lines, as `compact_lines` does,
/// as styled segments per line. Output is dimmed, except the source of the
/// file body a `read` result printed when its path names a language the TUI
/// highlights: its line numbers stay dim and its source is coloured.
///
/// Highlighting starts afresh at the first row shown and carries on through
/// the rows that follow it; rows shown after the elided middle start afresh
/// again, since the lines between them were never read.
pub fn tool_output(
  content : String,
  limit : Int32,
) -> Array[Array[@highlight.Segment]] {
  let lines = split_output_lines(content)
  let roles = roles(lines)
  let rows = compact_rows(lines.length(), limit)
  let preview : Array[Array[@highlight.Segment]] = []
  let mut row = 0
  while row < rows.length() {
    let index = match rows[row] {
      Gap(omitted) => {
        preview.push([dim(gap_text(omitted))])
        row += 1
        continue
      }
      Line(index) => index
    }
    guard roles[index] is Source(section~, language~, ..) else {
      preview.push([dim(lines[index])])
      row += 1
      continue
    }
    // The run of shown rows that follow one another in this file's body.
    let run = [index]
    row += 1
    while row < rows.length() &&
          rows[row] is Line(next) &&
          next == run[run.length() - 1] + 1 &&
          roles[next] is Source(section=next_section, ..) &&
          next_section == section {
      run.push(next)
      row += 1
    }
    let bars = [
      for line in run => {
        guard roles[line] is Source(bar~, ..) else { abort("not a source row") }
        bar
      }
    ]
    let sources = [ for offset, line in run => lines[line][bars[offset] + 1:] ]
    guard @highlight.highlight_lines(language, sources) is Some(highlighted) else {
      // `roles` only marks languages the TUI highlights.
      abort("no highlighting for \{language}")
    }
    for offset, line in run {
      preview.push(
        [dim(lines[line][:bars[offset] + 1].to_owned()), ..highlighted[offset]],
      )
    }
  }
  preview
}

///|
/// `text` in the dim style the TUI gives tool output.
fn dim(text : String) -> @highlight.Segment {
  { text, style: @style.dim, }
}
