// Pure parsing for editor position suffixes (`:line`, `:line:col`, `#L<line>`)
// and terminal OSC 8 `file://` hyperlinks.

///|
/// Result of splitting a trailing editor position suffix (`:line`, `:line:col`,
/// or `#L<line>`) from a path.
#derive(Eq, @debug.Debug)
pub(all) struct PositionSuffix {
  /// Underlying path with any valid trailing position suffix removed.
  path : String
  /// Exact raw spelling of the matched suffix (preserving leading zeros), or
  /// `""` when no valid suffix is present.
  suffix : String
  /// Parsed 1-based editor location, or `None` when no valid suffix is present.
  range : @common.Range?
}

///|
/// Decoded terminal `file://` URL path and optional 1-based editor range.
#derive(Eq, @debug.Debug)
pub(all) struct FileUrl {
  /// Percent-decoded slash-rooted path (for example `"/work/main.mbt"` or
  /// `"/C:/Users/alice/main.mbt"`).
  path : String
  /// Optional 1-based editor range parsed from a `#L...` fragment or
  /// `:line[:col]` / `:start-end` suffix.
  range : @common.Range?
}

///|
fn parse_positive_digits(text : StringView) -> Int32? {
  guard !text.is_empty() && text.all(ch => ch >= '0' && ch <= '9') else {
    return None
  }
  let parsed = @string.parse_int(text, radix=10) catch { _ => 0 }
  if parsed > 0 {
    Some(parsed)
  } else {
    None
  }
}

///|
/// Parse a conventional trailing `:line`, `:line:col`, or `#L<line>` editor
/// position suffix (1-based positive `Int32` values).
///
/// Preserves the exact raw spelling of a valid suffix (including leading zeros)
/// in `suffix` so callers can reattach it after resolving a session artifact.
/// Leaves `path` unchanged with `suffix: ""` and `range: None` when no valid
/// suffix is present.
pub fn parse_position_suffix(path : String) -> PositionSuffix {
  if path.rev_split_once("#L") is Some((base, line_text)) &&
    !base.is_empty() &&
    parse_positive_digits(line_text) is Some(line) {
    return {
      path: base.to_owned(),
      suffix: "#L" + line_text.to_owned(),
      range: Some(Range(line, 1, line, 1)),
    }
  }
  guard path.rev_split_once(":") is Some((before_last, last_text)) &&
    !before_last.is_empty() &&
    parse_positive_digits(last_text) is Some(last) else {
    return { path, suffix: "", range: None, }
  }
  if before_last.rev_split_once(":") is Some((base, line_text)) &&
    !base.is_empty() &&
    parse_positive_digits(line_text) is Some(line) {
    return {
      path: base.to_owned(),
      suffix: ":\{line_text}:\{last_text}",
      range: Some(Range(line, last, line, last)),
    }
  }
  {
    path: before_last.to_owned(),
    suffix: ":\{last_text}",
    range: Some(Range(last, 1, last, 1)),
  }
}

///|
/// Parse a `#L<line>`, `#L<start>-<end>`, or `#L<start>-L<end>` URL fragment.
fn parse_terminal_fragment_range(fragment : String) -> @common.Range? {
  guard fragment.strip_prefix("L") is Some(line_text) else { return None }
  if parse_positive_digits(line_text) is Some(line) {
    return Some(Range(line, 1, line, 1))
  }
  guard line_text.split_once("-") is Some((start_text, end_text)) &&
    parse_positive_digits(start_text) is Some(start_line) else {
    return None
  }
  let end_digits = end_text.strip_prefix("L").unwrap_or(end_text)
  if parse_positive_digits(end_digits) is Some(end_line) &&
    end_line >= start_line {
    Some(Range(start_line, 1, end_line, 1))
  } else {
    None
  }
}

///|
/// Split an unescaped trailing `:line`, `:line:col`, or `:start-end` suffix
/// from a raw (still percent-encoded) URL path so percent-encoded literal
/// filenames such as `%3A10` or `%23L12` remain intact.
///
/// The caller splits off any `#fragment` before invoking this helper, so
/// delegating single-line `:line` / `:line:col` suffixes to
/// `parse_position_suffix` cannot trigger its `#L` branch.
fn split_raw_terminal_colon_suffix(
  raw_path : String,
) -> (String, @common.Range?) {
  if raw_path.rev_split_once(":") is Some((before_last, last_text)) &&
    !before_last.is_empty() &&
    last_text.split_once("-") is Some((start_text, end_text)) &&
    parse_positive_digits(start_text) is Some(start_line) &&
    parse_positive_digits(end_text) is Some(end_line) &&
    end_line >= start_line {
    return (before_last.to_owned(), Some(Range(start_line, 1, end_line, 1)))
  }
  let parsed = parse_position_suffix(raw_path)
  (parsed.path, parsed.range)
}

///|
fn terminal_hostname_matches(host : StringView, known : StringView) -> Bool {
  if host.equal_ignore_ascii_case(known) {
    return true
  }
  fn strip_local_suffix(name : StringView) -> StringView {
    if name.length() > 6 &&
      name.exact_view(start=name.length() - 6).equal_ignore_ascii_case(".local") {
      name.exact_view(end=name.length() - 6)
    } else {
      name
    }
  }

  let bare_host = strip_local_suffix(host)
  let bare_known = strip_local_suffix(known)
  !bare_host.is_empty() &&
  !bare_host.contains(".") &&
  !bare_known.contains(".") &&
  bare_host.equal_ignore_ascii_case(bare_known)
}

///|
/// Decode a terminal `file://` URL into a slash-rooted `FileUrl` by splitting
/// unescaped `#fragment` / `:line[:col]` / `:start-end` suffixes before
/// percent-decoding via `@uri.local_file_path`.
///
/// Always accepts empty (`file:///...`) and `localhost` authorities
/// (case-insensitively). When `device_hostname` is provided and non-empty after
/// trimming, requires a case-insensitive match with single-label `.local` <->
/// short-hostname equivalence. When `device_hostname` is omitted (Desktop Local
/// sessions do not report a machine hostname to the frontend), OSC 8 host
/// authorities emitted by tools like `ls --hyperlink` or
/// `rg --hyperlink-format=default` are accepted and constrained strictly by
/// downstream workspace containment without invoking system openers.
pub fn parse_terminal_file_url(
  url : String,
  device_hostname? : String,
) -> FileUrl? {
  guard @uri.is_file_url(url) && !url.contains("?") else { return None }
  let (base_url, fragment) : (String, String?) = match url.split_once("#") {
    Some((head, tail)) => (head.to_owned(), Some(tail.to_owned()))
    None => (url, None)
  }
  let raw_path = if base_url =~ (
      re"^(?i:file://(?:localhost)?)" +
      (re"/.*" as rest)
    ) {
    rest.to_owned()
  } else if base_url =~ (
      re"^(?i:file://)" +
      (re"[^/?#@:]+" as host) +
      (re"/.*" as rest)
    ) {
    if device_hostname is Some(known) {
      let known = known.trim()
      if !known.is_empty() && !terminal_hostname_matches(host, known) {
        return None
      }
    }
    rest.to_owned()
  } else {
    return None
  }
  let (raw_base_path, range) = match fragment {
    Some(frag) => {
      guard parse_terminal_fragment_range(frag) is Some(range) else {
        return None
      }
      (raw_path, Some(range))
    }
    None => split_raw_terminal_colon_suffix(raw_path)
  }
  guard @uri.local_file_path("file://" + raw_base_path) is Some(decoded_path) &&
    !decoded_path.has_suffix("/") &&
    !decoded_path.contains("\\") else {
    return None
  }
  Some({ path: decoded_path, range, })
}
