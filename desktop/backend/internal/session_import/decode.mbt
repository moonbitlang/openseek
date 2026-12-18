///|
const MaxArtifactFileBytes : Int32 = 8 * 1024 * 1024

///|
const MaxImportedArtifactsBytes : Int32 = 16 * 1024 * 1024

///|
fn safe_legacy_relative(relative : String) -> Bool {
  guard !relative.is_empty() &&
    !relative.has_prefix("/") &&
    !relative.has_suffix("/") &&
    !relative.contains("\\") &&
    !relative.contains(":") &&
    !relative.contains("\u{0}") else {
    return false
  }
  let parts : Array[String] = [ for p in relative.split("/") => p.to_owned() ]
  !parts.is_empty() &&
  !parts.any(part => part is ("" | "." | "..") || part.has_prefix("."))
}

///|
fn decode_artifacts(
  dataset : Map[String, Json],
  session_id : String,
  total_bytes : Ref[Int32],
) -> Array[ImportedArtifact] raise {
  guard dataset.get("/api/artifacts/" + session_id) is Some(raw) else {
    return []
  }
  guard raw is String(serialized) else {
    raise SessionImportError("The export contains an invalid artifact bundle.")
  }
  guard (@json.parse(serialized) catch {
      _ =>
        raise SessionImportError(
          "The export contains an invalid artifact bundle.",
        )
    })
    is Object(entries) else {
    raise SessionImportError("The export contains an invalid artifact bundle.")
  }
  let artifacts : Array[ImportedArtifact] = []
  let seen : Map[String, Bool] = Map([])
  for path, value in entries {
    guard value is String(content) else {
      raise SessionImportError("The export contains an invalid artifact entry.")
    }
    guard @workspace_file_ref.parse(
        @workspace_file_ref.ArtifactFenceLanguage,
        path,
        closed=true,
      )
      is Some(reference) &&
      reference.artifact_location() is Some(location) else {
      // Non-session workspace paths embedded in exports are not restored into
      // the session's artifact directory.
      continue
    }
    let dedup_key = match location {
      SessionArtifact(name) => "artifacts/" + name
      LegacyScratchArtifact(relative) => {
        if !safe_legacy_relative(relative) {
          raise SessionImportError(
            "The export contains an unsafe artifact path.",
          )
        }
        "scratch/artifact/" + relative
      }
    }
    if seen.contains(dedup_key) {
      raise SessionImportError(
        "The export contains duplicate artifact entries.",
      )
    }
    seen[dedup_key] = true
    let byte_len = @utf8.encode(content).length()
    guard byte_len <= MaxArtifactFileBytes &&
      total_bytes.val + byte_len <= MaxImportedArtifactsBytes else {
      raise SessionImportError("The export exceeds the artifact import limit.")
    }
    total_bytes.val += byte_len
    artifacts.push({ location, content, })
  }
  artifacts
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
  let sessions : Array[Record] = []
  let keys : Map[String, Bool] = Map([])
  let mut original : String? = None
  let ids : Map[String, Bool] = Map([])
  let artifact_bytes : Ref[Int32] = Ref(0)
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
    let artifacts = decode_artifacts(dataset, id, artifact_bytes)
    sessions.push({
      title: if prompt.is_blank() {
        "Imported conversation"
      } else {
        prompt
      },
      session,
      artifacts,
    })
  }
  sessions
}
