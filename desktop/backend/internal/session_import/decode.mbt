///|
pub const MaxArtifactBytes : Int32 = 8_388_608

///|
pub const MaxArtifactsTotalBytes : Int32 = 16_777_216

///|
pub const MaxArtifactFiles : Int32 = 64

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
      match @workspace_file_ref.classify_export_artifact_path(raw_path) {
        SessionArtifact(location) => {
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
        InvalidSessionArtifact =>
          raise SessionImportError(
            "The export contains an invalid artifact path.",
          )
        WorkspacePath => {
          let canonical = @workspace_file_ref.normalize_relative_path(raw_path).unwrap()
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
