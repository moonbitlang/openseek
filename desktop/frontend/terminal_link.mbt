// Parsing and workspace-scoped editor routing for terminal OSC 8 `file://`
// hyperlinks. Keeps `file://` handling strictly in URI space and opens both
// Host and Cloud targets through `open_editor_resource`.

///|
/// Parse a `#L<line>`, `#L<start>-<end>`, or `#L<start>-L<end>` URL fragment.
fn parse_terminal_fragment_range(fragment : String) -> @common.Range? {
  guard fragment.strip_prefix("L") is Some(line_text) else { return None }
  if parse_positive_digits(line_text) is Some(line) {
    return Some(@common.Range(line, 1, line, 1))
  }
  guard line_text.split_once("-") is Some((start_text, end_text)) &&
    parse_positive_digits(start_text) is Some(start_line) else {
    return None
  }
  let end_digits = end_text.strip_prefix("L").unwrap_or(end_text)
  if parse_positive_digits(end_digits) is Some(end_line) &&
    end_line >= start_line {
    Some(@common.Range(start_line, 1, end_line, 1))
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
/// `parse_editor_position_suffix` cannot trigger its `#L` branch.
fn split_raw_terminal_colon_suffix(
  raw_path : String,
) -> (String, @common.Range?) {
  if raw_path.rev_split_once(":") is Some((before_last, last_text)) &&
    !before_last.is_empty() &&
    last_text.split_once("-") is Some((start_text, end_text)) &&
    parse_positive_digits(start_text) is Some(start_line) &&
    parse_positive_digits(end_text) is Some(end_line) &&
    end_line >= start_line {
    return (
      before_last.to_owned(),
      Some(@common.Range(start_line, 1, end_line, 1)),
    )
  }
  let (base, _, range) = parse_editor_position_suffix(raw_path)
  (base, range)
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
/// Decode a terminal `file://` URL into `(slash_rooted_path, range)` by
/// splitting unescaped `#fragment` / `:line[:col]` / `:start-end` suffixes
/// before percent-decoding via `@uri.local_file_path`.
///
/// Accepts empty/`localhost` authority as well as an OSC 8 host authority when
/// it matches the owning device's hostname. When `device_hostname` is `None`
/// (currently Desktop local and Cloud sessions, which do not report a machine
/// or pod hostname to the frontend), host authorities emitted by tools like
/// `ls --hyperlink` or `rg --hyperlink-format=default` are still accepted and
/// constrained strictly by downstream workspace containment.
fn parse_terminal_file_url(
  url : String,
  device_hostname : String?,
) -> (String, @common.Range?)? {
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
  Some((decoded_path, range))
}

///|
/// Resolve a normalized Cloud container `file://` path strictly under the
/// active session's workspace (`/workspace/<rel>`,
/// `/var/lib/cloud-agents/sessions/<session>/workspace/<rel>`, or
/// `/sessions/<session>/workspace/<rel>`).
fn cloud_terminal_file_path(session : String, path : String) -> String? {
  let uri = @common.Uri::from(scheme="file", path~) catch { _ => return None }
  let normalized = @common.ext_uri.normalize_path(uri).path
  let relative = if normalized.strip_prefix("/workspace/") is Some(rest) {
    Some(rest.to_owned())
  } else if normalized.strip_prefix(
      "/var/lib/cloud-agents/sessions/\{session}/workspace/",
    )
    is Some(rest) {
    Some(rest.to_owned())
  } else if normalized.strip_prefix("/sessions/\{session}/workspace/")
    is Some(rest) {
    Some(rest.to_owned())
  } else {
    None
  }
  match relative {
    Some(rel) if !rel.is_empty() && !rel.has_prefix("/") && !rel.has_suffix("/") =>
      Some(rel)
    _ => None
  }
}

///|
/// Route an activated terminal hyperlink: `http(s)://` opens via
/// `ExternalLinkClicked`; workspace `file://` opens directly in the owning
/// Host or Cloud editor panel via `open_editor_resource` and never invokes
/// `host.open_path` or external/system openers.
fn open_terminal_link(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  url : String,
) -> (@cmd.Cmd, Model) {
  let trimmed = url.trim().to_owned()
  guard !trimmed.is_empty() && !trimmed.contains_any(chars="\t\r\n") else {
    return (@cmd.none, model)
  }
  if @preview.is_web_url(trimmed) {
    return update_msg(dispatch, ExternalLinkClicked(trimmed), model)
  }
  guard model.ready_workspace_root() is Some(workspace_root) else {
    return (@cmd.none, model)
  }
  let target : (@common.Uri, @common.Range?)? = if model.cloud_selected() {
    match model.cloud_identity() {
      Some(@interop.Cloud(session~, ..)) =>
        parse_terminal_file_url(trimmed, None).bind(parsed => {
          cloud_terminal_file_path(session, parsed.0).map(relative => {
            (
              @resource.join_relative(workspace_root, Relative(relative)),
              parsed.1,
            )
          })
        })
      _ => None
    }
  } else {
    model
    .active_checkout()
    .bind(active => {
      let device_hostname = model
        .device(active.owner.channel)
        .bind(device => device.hostname)
      parse_terminal_file_url(trimmed, device_hostname).bind(parsed => {
        @resource.of_path(active.owner.channel, parsed.0).bind(candidate => {
          @resource.relative_file_to(candidate, workspace_root).map(_ => {
            (candidate, parsed.1)
          })
        })
      })
    })
  }
  guard target is Some((resource, range)) else { return (@cmd.none, model) }
  open_editor_resource(dispatch, model, resource, range)
}
