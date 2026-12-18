///|
const CanonicalArtifactPrefix = "artifact/"

///|
const LegacyArtifactPrefix = "scratch/artifact/"

///|
const MaxFlatArtifactNameBytes : Int32 = 128

///|
pub const MaxArtifactBytes : Int32 = 8_388_608

///|
pub const MaxArtifactsTotalBytes : Int32 = 16_777_216

///|
pub const MaxArtifactFiles : Int32 = 64

///|
const MaxImportArtifactDepth = 8

///|
const MaxImportSegmentBytes = 255

///|
fn is_ascii_alpha(unit : UInt16) -> Bool {
  (unit >= 'a' && unit <= 'z') || (unit >= 'A' && unit <= 'Z')
}

///|
fn ascii_lower(value : String) -> String {
  let out = StringBuilder()
  for unit in value {
    if unit >= 'A' && unit <= 'Z' {
      out.write_char((unit.to_int() + 32).unsafe_to_char())
    } else {
      out.write_char(unit)
    }
  }
  out.to_string()
}

///|
fn has_ascii_prefix_ignore_case(value : String, prefix : String) -> Bool {
  if value.length() < prefix.length() {
    return false
  }
  for i in 0..<prefix.length() {
    let a = value[i]
    let b = prefix[i]
    let lower_a = if a >= 'A' && a <= 'Z' { a + 32 } else { a }
    let lower_b = if b >= 'A' && b <= 'Z' { b + 32 } else { b }
    if lower_a != lower_b {
      return false
    }
  }
  true
}

///|
fn is_absolute_or_uri(path : String) -> Bool {
  path.has_prefix("/") ||
  path.has_prefix("\\") ||
  path == "~" ||
  path.has_prefix("~/") ||
  path.has_prefix("~\\") ||
  has_ascii_prefix_ignore_case(path, "file:") ||
  (path.length() >= 2 && is_ascii_alpha(path[0]) && path[1] == ':')
}

///|
fn is_windows_reserved_device_name(segment : String) -> Bool {
  let raw_stem = match segment.find(".") {
    Some(index) => segment.exact_view(end=index).to_owned()
    None => segment
  }
  let mut end = raw_stem.length()
  while end > 0 && raw_stem[end - 1] == ' ' {
    end -= 1
  }
  let stem = raw_stem.exact_view(end~).to_owned()
  let upper = StringBuilder()
  for ch in stem {
    if ch >= 'a' && ch <= 'z' {
      upper.write_char((ch.to_int() - 32).unsafe_to_char())
    } else {
      upper.write_char(ch)
    }
  }
  upper.to_string()
  is ("CON"
  | "PRN"
  | "AUX"
  | "NUL"
  | "CONIN$"
  | "CONOUT$"
  | "COM1"
  | "COM2"
  | "COM3"
  | "COM4"
  | "COM5"
  | "COM6"
  | "COM7"
  | "COM8"
  | "COM9"
  | "COM¹"
  | "COM²"
  | "COM³"
  | "LPT1"
  | "LPT2"
  | "LPT3"
  | "LPT4"
  | "LPT5"
  | "LPT6"
  | "LPT7"
  | "LPT8"
  | "LPT9"
  | "LPT¹"
  | "LPT²"
  | "LPT³")
}

///|
fn has_unsafe_segment_chars(segment : String) -> Bool {
  if segment.has_suffix(".") || segment.has_suffix(" ") {
    return true
  }
  for ch in segment {
    let code = ch.to_int()
    if code < 0x20 ||
      ch is ('/' | '\\' | ':' | '<' | '>' | '"' | '|' | '?' | '*') {
      return true
    }
  }
  false
}

///|
fn skipped_entry_name(segment : String) -> Bool {
  segment.is_empty() ||
  segment == "." ||
  segment == ".." ||
  @utf8.encode(segment).length() > MaxImportSegmentBytes ||
  has_unsafe_segment_chars(segment) ||
  is_windows_reserved_device_name(segment) ||
  segment.has_prefix(".sync-tmp-") ||
  segment
  is (".git"
  | "_build"
  | "target"
  | "node_modules"
  | ".mooncakes"
  | ".DS_Store")
}

///|
/// Canonicalize a portable relative path using the shared OpenSeek grammar:
/// rejects absolute/URI/drive paths, control characters, trailing slashes, and
/// `..`; converts `\` to `/` and folds empty and `.` segments.
fn normalize_export_artifact_path(raw : String) -> String? {
  guard !raw.is_empty() &&
    !raw.contains_char('\u{0}') &&
    !raw.contains_char('\t') &&
    !raw.contains_char('\n') &&
    !raw.contains_char('\r') &&
    !raw.contains("://") &&
    !is_absolute_or_uri(raw) else {
    return None
  }
  let replaced = raw.replace_all(old="\\", new="/")
  guard !replaced.has_suffix("/") else { return None }
  let segments : Array[String] = []
  for part in replaced.split("/") {
    let segment = part.to_owned()
    if segment == ".." {
      return None
    }
    if segment.is_empty() || segment == "." {
      continue
    }
    segments.push(segment)
  }
  guard !segments.is_empty() else { return None }
  Some(segments.join("/"))
}

///|
/// Validate an exported artifact key. Returns:
/// - `Some(SessionArtifact(name))` for canonical flat `artifact/<name>` entries
/// - `Some(LegacyScratchArtifact(rel))` for legacy `scratch/artifact/<rel>` entries
/// - `None` for safe workspace-relative entries (including nested `artifact/a/b.html`)
///   bundled only for standalone offline viewing
/// or raises `SessionImportError` for unsafe paths.
fn classify_export_artifact_path(
  raw : String,
) -> @workspace_file_ref.ArtifactLocation? raise {
  let invalid = "The export contains an invalid artifact path."
  guard normalize_export_artifact_path(raw) is Some(canonical) else {
    raise SessionImportError(invalid)
  }
  if canonical.strip_prefix(CanonicalArtifactPrefix) is Some(rest) {
    let name = rest.to_owned()
    if name.contains("/") {
      // Nested paths under `artifact/` belong to the workspace, not the flat
      // session artifact store.
      return None
    }
    if name.has_prefix(".") {
      // Hidden entries under `artifact/` are not session artifacts.
      if has_unsafe_segment_chars(name) || is_windows_reserved_device_name(name) {
        raise SessionImportError(invalid)
      }
      return None
    }
    guard !skipped_entry_name(name) &&
      @utf8.encode(name).length() <= MaxFlatArtifactNameBytes else {
      raise SessionImportError(invalid)
    }
    return Some(SessionArtifact(name))
  }
  guard canonical.strip_prefix(LegacyArtifactPrefix) is Some(rest) else {
    return None
  }
  let rel = rest.to_owned()
  guard !rel.is_empty() else { raise SessionImportError(invalid) }
  let rel_parts = rel.split("/").collect()
  guard !rel_parts.is_empty() &&
    rel_parts.length() <= MaxImportArtifactDepth + 1 else {
    raise SessionImportError(invalid)
  }
  for segment in rel_parts {
    guard !skipped_entry_name(segment.to_owned()) else {
      raise SessionImportError(invalid)
    }
  }
  Some(LegacyScratchArtifact(rel))
}

///|
/// Return the validated session artifact location when `raw` is a portable,
/// import-safe session artifact path (`artifact/<name>` or legacy
/// `scratch/artifact/<rel>`), or `None` otherwise. Shared with local export so
/// exported datasets stay within import validation rules.
pub fn valid_session_artifact_location(
  raw : String,
) -> @workspace_file_ref.ArtifactLocation? {
  classify_export_artifact_path(raw) catch {
    _ => None
  }
}

///|
pub fn ascii_lower_path(value : String) -> String {
  ascii_lower(value)
}

///|
fn decode_artifacts(
  dataset : Map[String, Json],
  source_ids : Map[String, Bool],
) -> Map[String, Array[ImportedArtifact]] raise {
  let by_source : Map[String, Array[ImportedArtifact]] = Map([])
  let mut restored_files = 0
  let mut restored_bytes = 0
  let mut non_restored_files = 0
  let mut non_restored_bytes = 0
  for key, raw_entry in dataset {
    guard key.strip_prefix("/api/artifacts/") is Some(owner) else { continue }
    let owner_id = owner.to_owned()
    guard source_ids.contains(owner_id) else {
      raise SessionImportError(
        "The export contains an invalid artifact record.",
      )
    }
    let parsed_entry : Json? = match raw_entry {
      String(serialized) => Some(@json.parse(serialized)) catch { _ => None }
      _ => None
    }
    guard parsed_entry is Some(Object(entries)) else {
      raise SessionImportError(
        "The export contains an invalid artifact record.",
      )
    }
    let restored : Array[ImportedArtifact] = []
    let restored_by_ns : Map[String, String] = Map([])
    let file_keys : Map[String, String] = Map([])
    let dir_prefixes : Map[String, Unit] = Map([])
    let seen_non_restored : Map[String, String] = Map([])
    for raw_path, raw_content in entries {
      guard raw_content is String(content) && !content.contains_char('\u{0}') else {
        raise SessionImportError(
          "The export contains an invalid artifact record.",
        )
      }
      let byte_len = @utf8.encode(content).length()
      match classify_export_artifact_path(raw_path) {
        Some(location) => {
          let (ns_key, folded, legacy_rel) = match location {
            SessionArtifact(name) =>
              ("artifacts/" + name, "artifacts/" + ascii_lower(name), None)
            LegacyScratchArtifact(rel) =>
              (
                "scratch/artifact/" + rel,
                "scratch/artifact/" + ascii_lower(rel),
                Some(rel),
              )
          }
          match restored_by_ns.get(ns_key) {
            Some(existing) => {
              guard existing == content else {
                raise SessionImportError(
                  "The export contains conflicting duplicate artifact paths.",
                )
              }
              continue
            }
            None => ()
          }
          if file_keys.get(folded) is Some(other) && other != ns_key {
            raise SessionImportError(
              "The export contains conflicting duplicate artifact paths.",
            )
          }
          guard !dir_prefixes.contains(folded) else {
            raise SessionImportError(
              "The export contains conflicting artifact file and directory paths.",
            )
          }
          if legacy_rel is Some(rel) {
            let parts = rel.split("/").collect()
            let mut prefix = "scratch/artifact"
            for i in 0..<(parts.length() - 1) {
              let segment = ascii_lower(parts[i].to_owned())
              prefix = "\{prefix}/\{segment}"
              guard !file_keys.contains(prefix) else {
                raise SessionImportError(
                  "The export contains conflicting artifact file and directory paths.",
                )
              }
              dir_prefixes[prefix] = ()
            }
          }
          guard restored_files < MaxArtifactFiles &&
            byte_len <= MaxArtifactBytes &&
            restored_bytes + byte_len <= MaxArtifactsTotalBytes else {
            raise SessionImportError(
              "The export contains artifacts that exceed the import size limit.",
            )
          }
          restored_files += 1
          restored_bytes += byte_len
          file_keys[folded] = ns_key
          restored_by_ns[ns_key] = content
          restored.push({ location, content, })
        }
        None => {
          let canonical = normalize_export_artifact_path(raw_path).unwrap()
          match seen_non_restored.get(canonical) {
            Some(existing) => {
              guard existing == content else {
                raise SessionImportError(
                  "The export contains conflicting duplicate artifact paths.",
                )
              }
              continue
            }
            None => ()
          }
          guard non_restored_files < MaxArtifactFiles &&
            byte_len <= MaxArtifactBytes &&
            non_restored_bytes + byte_len <= MaxArtifactsTotalBytes else {
            raise SessionImportError(
              "The export contains artifacts that exceed the import size limit.",
            )
          }
          non_restored_files += 1
          non_restored_bytes += byte_len
          seen_non_restored[canonical] = content
        }
      }
    }
    if !restored.is_empty() {
      by_source[owner_id] = restored
    }
  }
  by_source
}

///|
fn decode(text : String, imported : String) -> Array[Record] raise {
  guard @json.parse(text) is Object(dataset) &&
    dataset.get("/api/sessions") is Some(String(listing)) &&
    @json.parse(listing) is Array(rows) &&
    !rows.is_empty() else {
    raise SessionImportError(
      "Expected an OpenSeek conversation export JSON file.",
    )
  }
  let decoded : Array[(String, String, @agent_session.Session)] = []
  let keys : Map[String, Bool] = Map([])
  let mut original : String? = None
  let ids : Map[String, Bool] = Map([])
  for row in rows {
    guard row
      is {
        "key": String(key),
        "id": String(id),
        "first_prompt": String(prompt),
        ..
      } &&
      !key.is_empty() &&
      !keys.contains(key) &&
      dataset.get("/api/sessions/" + key) is Some(String(envelope)) &&
      @json.parse(envelope) is { "found": true, "events": String(events), .. } else {
      raise SessionImportError(
        "The export contains a missing or invalid session record.",
      )
    }
    keys[key] = true
    let parsed = @log.parse_events(events)
    guard parsed.header is Some(header) &&
      parsed.errors.is_empty() &&
      !parsed.partial_tail else {
      raise SessionImportError(
        "The export contains an unsupported, damaged or incomplete session log.",
      )
    }
    for index, event in parsed.events {
      guard event.sequence() == index + 1 else {
        raise SessionImportError("Session event sequences must be contiguous.")
      }
    }
    if original is None {
      original = Some(id)
    }
    let parent = original.unwrap()
    guard !ids.contains(id) && (id == parent || id.has_prefix(parent + "-sr-")) else {
      raise SessionImportError("Expected one conversation and its subruns.")
    }
    ids[id] = true
    let suffix = id.exact_view(start=parent.length()).to_owned()
    guard suffix.all(c => c.is_ascii_digit() || c == '-' || c == 's' || c == 'r') else {
      raise SessionImportError("Invalid subrun session id.")
    }
    let local_id = imported + suffix
    let session = @log.session_from_parse(
      parsed,
      id=local_id,
      system_prompt=header.system_prompt,
    )
    decoded.push(
      (
        id,
        if prompt.is_blank() {
          "Imported conversation"
        } else {
          prompt
        },
        session,
      ),
    )
  }
  let artifacts_by_source = decode_artifacts(dataset, ids)
  let sessions : Array[Record] = []
  for entry in decoded {
    let (source_id, title, session) = entry
    sessions.push({
      title,
      session,
      artifacts: artifacts_by_source.get(source_id).unwrap_or([]),
    })
  }
  sessions
}
