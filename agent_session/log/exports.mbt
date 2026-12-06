// Deliberate exports whose consumers live outside this workspace (see
// shrink_package.md).

///|
/// pub(all): cmd/viz_app (its own module — invisible to this workspace's
/// analyze) constructs ParsedLog literals for its view fixtures.

///|
/// The result of parsing a session file line by line. `header` is the
/// identity record found on the first content line, when present; `events`
/// are the records that decoded cleanly (in file order); `errors` are
/// individual lines that failed to decode; `partial_tail` is true when the
/// final line looked like a half-written record from a process that exited
/// mid-append.
#derive(Eq, Debug)
pub(all) struct ParsedLog {
  header : SessionFileHeader?
  events : Array[@agent_session.SessionEvent]
  errors : Array[LineError]
  partial_tail : Bool
}

///|
fn parse_lines_into(
  lines : ArrayView[String],
  base_line : Int32,
  ends_with_newline : Bool,
  first_content_in : Bool,
  header_in : SessionFileHeader?,
  events : Array[@agent_session.SessionEvent],
  errors : Array[LineError],
) -> (SessionFileHeader?, Bool, Bool) {
  let mut header = header_in
  let mut first_content_line = first_content_in
  let mut partial_tail = false
  fn note_bad_line(
    line_number : Int32,
    line : String,
    torn : Bool,
    message : String,
  ) -> Unit {
    if torn {
      partial_tail = true
    } else {
      errors.push({ line_number, content: line, message, })
    }
  }

  for index, line in lines {
    let line_number = base_line + index + 1
    if line.is_blank() {
      continue
    }
    let may_be_header = first_content_line
    first_content_line = false
    let torn = index == lines.length() - 1 && !ends_with_newline
    let json = @json.parse(line) catch {
      error => {
        note_bad_line(line_number, line, torn, "\{error}")
        continue
      }
    }
    if may_be_header && classify_header(json) is Header(parsed_header) {
      header = Some(parsed_header)
      continue
    }
    let event : @agent_session.SessionEvent = @json.from_json(json) catch {
      error => {
        note_bad_line(line_number, line, torn, "\{error}")
        continue
      }
    }
    events.push(event)
  }
  (header, first_content_line, partial_tail)
}

///|
/// Parse a session file into a header record and typed `SessionEvent`s,
/// tolerating a truncated trailing line and per-line decode failures. Blank
/// lines are ignored. The first content line is read as the header when it is
/// one; a header-less text (a bare event log) still parses with
/// `header=None`. A decode failure on any line other than an unterminated
/// final line is recorded as a `LineError` and parsing continues.
pub fn parse_events(text : String) -> ParsedLog {
  let events : Array[@agent_session.SessionEvent] = []
  let errors : Array[LineError] = []
  let ends_with_newline = text.has_suffix("\n")
  let lines : Array[String] = text
    .split("\n")
    .map(line => line.to_owned())
    .collect()
  let (header, _, partial_tail) = parse_lines_into(
    lines,
    0,
    ends_with_newline,
    true,
    None,
    events,
    errors,
  )
  { header, events, errors, partial_tail, }
}
