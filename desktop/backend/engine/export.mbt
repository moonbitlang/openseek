///|
/// The exact store selection and display metadata for one session export.
priv struct SessionExport {
  manager : EngineManager
  session : String
  workspace : @pathx.Absolute
  root : @pathx.Absolute
  title : String
}

///|
/// Validate a window request and bind it to one registered live or archived
/// store. The workspace path comes from a host-produced conversation row, but
/// is still checked against the current registry before any file is read.
async fn SessionExport::SessionExport(
  manager : EngineManager,
  payload : @protocol.SessionExportPayload,
) -> SessionExport {
  let session = payload.session.trim().to_owned()
  guard @session_store.safe_session_id(session) else {
    raise EngineError("session id is not safe for export")
  }
  let requested = @pathx.Absolute::parse_resource_path(payload.workspace)
  guard manager.workspaces.registered_dir(requested) is Some(workspace) else {
    raise EngineError("\{payload.workspace} is not a registered workspace")
  }
  let live = @workspaces.store_root(workspace)
  let root = if payload.archived {
    @session_store.archived_root(live)
  } else {
    live
  }
  guard @fsx.exists(root.join("sessions").join(session).to_path()) else {
    raise EngineError(
      if payload.archived {
        "no archived record for this conversation"
      } else {
        "no durable record for this conversation"
      },
    )
  }
  { manager, session, workspace, root, title: payload.title, }
}

///|
/// Whether a family member is the selected session or one direct subrun.
/// Nested descendants belong to their direct parent's own export, matching
/// `inspect --export-session`.
fn SessionExport::includes(self : SessionExport, candidate : String) -> Bool {
  candidate == self.session ||
  (
    @wire.split_child_session_id(candidate) is Some((parent, _)) &&
    parent == self.session
  )
}

///|
const MaxExportReferences : Int32 = 2048

///|
const MaxExportCandidates : Int32 = 512

///|
const MaxExportReadBytes : Int64 = 32L * 1024L * 1024L

///|
priv struct CachedExportArtifact {
  content : String
  val_json : Int64
  val_html_extra : Int64
}

///|
priv struct ExportArtifactBudget {
  mut restored_files : Int32
  mut restored_bytes : Int64
  mut workspace_files : Int32
  mut workspace_bytes : Int64
  mut references_examined : Int32
  mut candidates_checked : Int32
  mut bytes_read : Int64
  mut json_bytes_remaining : Int64
  mut multipart_bytes_remaining : Int64?
}

///|
fn ExportArtifactBudget::new(
  base_json_bytes : Int64,
  base_html_bytes : Int64,
  max_multipart_bytes : Int32?,
) -> ExportArtifactBudget {
  let json_cap = @session_import.MaxImportBytes.to_int64() - 64L * 1024L
  let json_remaining = json_cap - base_json_bytes
  let multipart_remaining = match max_multipart_bytes {
    Some(cap) => {
      let rem = cap.to_int64() - (base_json_bytes + base_html_bytes)
      Some(if rem > 0L { rem } else { 0L })
    }
    None => None
  }
  {
    restored_files: 0,
    restored_bytes: 0L,
    workspace_files: 0,
    workspace_bytes: 0L,
    references_examined: 0,
    candidates_checked: 0,
    bytes_read: 0L,
    json_bytes_remaining: if json_remaining > 0L {
      json_remaining
    } else {
      0L
    },
    multipart_bytes_remaining: multipart_remaining,
  }
}

///|
fn ExportArtifactBudget::exhausted(self : ExportArtifactBudget) -> Bool {
  self.references_examined >= MaxExportReferences ||
  self.json_bytes_remaining <= 0L ||
  (self.multipart_bytes_remaining is Some(rem) && rem <= 0L)
}

///|
fn ExportArtifactBudget::reads_exhausted(self : ExportArtifactBudget) -> Bool {
  self.exhausted() ||
  self.candidates_checked >= MaxExportCandidates ||
  self.bytes_read >= MaxExportReadBytes
}

///|
fn ExportArtifactBudget::max_next_raw_bytes(
  self : ExportArtifactBudget,
  is_session_artifact : Bool,
) -> Int32 {
  if self.reads_exhausted() {
    return 0
  }
  let bucket_bytes = if is_session_artifact {
    self.restored_bytes
  } else {
    self.workspace_bytes
  }
  let rem_bucket = @session_import.MaxArtifactsTotalBytes.to_int64() -
    bucket_bytes
  let rem_read = MaxExportReadBytes - self.bytes_read
  let mut limit = @session_import.MaxArtifactBytes.to_int64()
  if rem_bucket < limit {
    limit = rem_bucket
  }
  if self.json_bytes_remaining < limit {
    limit = self.json_bytes_remaining
  }
  if rem_read < limit {
    limit = rem_read
  }
  if self.multipart_bytes_remaining is Some(rem_mp) {
    let half = rem_mp / 2L
    if half < limit {
      limit = half
    }
  }
  if limit <= 0L {
    0
  } else {
    limit.to_int()
  }
}

///|
fn ExportArtifactBudget::can_fit(
  self : ExportArtifactBudget,
  json_cost : Int64,
  html_cost : Int64,
) -> Bool {
  guard json_cost <= self.json_bytes_remaining else { return false }
  match self.multipart_bytes_remaining {
    Some(rem) => json_cost + html_cost <= rem
    None => true
  }
}

///|
fn ExportArtifactBudget::charge(
  self : ExportArtifactBudget,
  json_cost : Int64,
  html_cost : Int64,
) -> Unit {
  self.json_bytes_remaining -= json_cost
  if self.multipart_bytes_remaining is Some(rem) {
    self.multipart_bytes_remaining = Some(rem - (json_cost + html_cost))
  }
}

///|
fn count_lt(text : String) -> Int64 {
  let mut count = 0L
  for ch in text {
    if ch == '<' {
      count += 1L
    }
  }
  count
}

///|
/// Exact serialized byte cost of a UTF-8 string embedded inside `StandaloneExport`
/// without materializing intermediate escaped strings:
/// - `json_bytes`: UTF-8 length of the double-JSON-escaped inner string (including `\"...\"`)
/// - `html_extra`: additional bytes in `conversation.html` where each `<` becomes `\u003c` (+5B)
fn double_json_escaped_cost(text : String) -> (Int64, Int64) {
  let mut json_bytes = 4L
  let mut html_extra = 0L
  for ch in text {
    let code = ch.to_int()
    if ch == '"' || ch == '\\' {
      json_bytes += 4L
    } else if ch == '\n' ||
      ch == '\r' ||
      ch == '\t' ||
      code == 0x08 ||
      code == 0x0c {
      json_bytes += 3L
    } else if code < 0x20 {
      json_bytes += 7L
    } else if ch == '<' {
      json_bytes += 1L
      html_extra += 5L
    } else if code < 0x80 {
      json_bytes += 1L
    } else if code < 0x800 {
      json_bytes += 2L
    } else if code < 0x10000 {
      json_bytes += 3L
    } else {
      json_bytes += 4L
    }
  }
  (json_bytes, html_extra)
}

///|
fn ExportArtifactBudget::entry_cost(
  key : String,
  val_json : Int64,
  val_html_extra : Int64,
) -> (Int64, Int64) {
  let (key_json, key_html_extra) = double_json_escaped_cost(key)
  let json_bytes = key_json + val_json + 16L
  (json_bytes, json_bytes + key_html_extra + val_html_extra)
}

///|
/// Freeze this conversation and its direct subruns into the visualizer's
/// standalone data entries. Record movement is blocked only while the files
/// are read; the native save dialog opens after this method returns.
async fn SessionExport::sessions(
  self : SessionExport,
  shell_html : String,
  bundle_js : String,
  max_multipart_bytes? : Int32,
) -> Array[@viz_export.Session] {
  let record_guard = self.manager.begin_record_read(self.session)
  defer self.manager.end_record_read(self.session, record_guard)
  let family = @session_store.family_in(self.root, self.session) catch {
    error => raise EngineError("session export failed: \{error}")
  }
  let entries : Array[(String, String)] = []
  let base_sessions : Array[@viz_export.Session] = []
  let root_str = self.root.to_string()
  let root_label = self.workspace.to_path().basename().to_owned()
  for entry_id in family {
    if !self.includes(entry_id) {
      continue
    }
    let events = @session_record.read_text(self.root, entry_id) catch {
      error => raise EngineError("session export failed: \{error}")
    }
    let key = "session-\{base_sessions.length()}"
    base_sessions.push(
      Session(
        key~,
        id=entry_id,
        root=root_str,
        root_label~,
        is_marker=true,
        // The standalone export does not sort a catalog of unrelated sessions;
        // omit the live server's cosmetic last-active timestamp and avoid an
        // unrelated filesystem stat in the export path.
        last_active=None,
        first_prompt=if entry_id == self.session { self.title } else { "" },
        events~,
      ),
    )
    entries.push((entry_id, events))
  }
  let base_exporter = @viz_export.StandaloneExport(shell_html, bundle_js)
  let base_json = base_exporter.json(base_sessions)
  let base_json_bytes = @utf8.encode(base_json).length().to_int64()
  let base_html_bytes = match max_multipart_bytes {
    Some(_) => {
      let rendered = base_exporter.render_json(base_json) catch { _ => "" }
      if rendered.is_empty() {
        base_json_bytes +
        @utf8.encode(shell_html).length().to_int64() +
        @utf8.encode(bundle_js).length().to_int64() +
        1024L
      } else {
        @utf8.encode(rendered).length().to_int64()
      }
    }
    None => 0L
  }
  let budget = ExportArtifactBudget::new(
    base_json_bytes, base_html_bytes, max_multipart_bytes,
  )
  let sessions : Array[@viz_export.Session] = []
  for entry in entries {
    let (entry_id, events) = entry
    let key = "session-\{sessions.length()}"
    sessions.push(
      Session(
        key~,
        id=entry_id,
        root=root_str,
        root_label~,
        is_marker=true,
        last_active=None,
        first_prompt=if entry_id == self.session { self.title } else { "" },
        events~,
        artifacts=self.artifacts(entry_id, events, budget),
      ),
    )
  }
  sessions
}

///|
/// Verify every untrusted directory hop from `self.root` down to a session
/// artifact file (`sessions/<session>/artifacts/<name>` or legacy
/// `sessions/<session>/scratch/artifact/<rel>`) is a real non-symlink entry
/// whose canonical path stays beneath `self.root/sessions/<session>`.
async fn SessionExport::validate_session_artifact_path(
  self : SessionExport,
  session : String,
  location : @workspace_file_ref.ArtifactLocation,
) -> (String, String)? {
  let root_real = @pathx.Path(@fs.realpath(self.root.to_string())).resolve()
  let sessions_dir = self.root.join("sessions")
  guard @fs.kind(sessions_dir.to_string(), follow_symlink=false) is Directory else {
    return None
  }
  let session_dir = sessions_dir.join(session)
  guard @fs.kind(session_dir.to_string(), follow_symlink=false) is Directory else {
    return None
  }
  let session_real = @pathx.Path(@fs.realpath(session_dir.to_string())).resolve()
  guard session_real.relative_to(root=root_real) is Some(_) else { return None }
  match location {
    SessionArtifact(name) => {
      let artifacts_dir = session_dir.join("artifacts")
      guard @fs.kind(artifacts_dir.to_string(), follow_symlink=false)
        is Directory else {
        return None
      }
      let artifacts_real = @pathx.Path(@fs.realpath(artifacts_dir.to_string())).resolve()
      guard artifacts_real.relative_to(root=session_real) is Some(_) else {
        return None
      }
      let target = artifacts_dir.join(name)
      guard @fs.kind(target.to_string(), follow_symlink=false) is Regular else {
        return None
      }
      Some((artifacts_dir.resource_path(), name))
    }
    LegacyScratchArtifact(rel) => {
      let scratch_dir = session_dir.join("scratch")
      guard @fs.kind(scratch_dir.to_string(), follow_symlink=false) is Directory else {
        return None
      }
      let legacy_dir = scratch_dir.join("artifact")
      guard @fs.kind(legacy_dir.to_string(), follow_symlink=false) is Directory else {
        return None
      }
      let legacy_real = @pathx.Path(@fs.realpath(legacy_dir.to_string())).resolve()
      guard legacy_real.relative_to(root=session_real) is Some(_) else {
        return None
      }
      let parts = rel.split("/").collect()
      guard !parts.is_empty() else { return None }
      let mut cur = legacy_dir
      let last = parts.length() - 1
      for i, part in parts {
        cur = cur.join(part.to_owned())
        let kind = @fs.kind(cur.to_string(), follow_symlink=false)
        if i < last {
          guard kind is Directory else { return None }
        } else {
          guard kind is Regular else { return None }
        }
      }
      Some((legacy_dir.resource_path(), rel))
    }
  }
}

///|
async fn SessionExport::artifacts(
  self : SessionExport,
  session : String,
  events : String,
  budget : ExportArtifactBudget,
) -> Map[String, String] {
  if budget.exhausted() {
    return Map([])
  }
  let files : Map[String, String] = Map([])
  let restored_by_canonical : Map[String, CachedExportArtifact?] = Map([])
  let restored_folded_files : Map[String, String] = Map([])
  let restored_folded_dirs : Map[String, Unit] = Map([])
  let workspace_by_canonical : Map[String, CachedExportArtifact?] = Map([])
  let wrapper_key = Json::string("/api/artifacts/\{session}").stringify()
  let wrapper_json = @utf8.encode(wrapper_key).length().to_int64() + 16L
  let wrapper_html = wrapper_json + count_lt(wrapper_key) * 5L
  let checkout = Some(@worktree.run_dir(self.workspace, self.session)) catch {
    _ => None
  }
  for event in @session_log.parse_events(events).events {
    if budget.exhausted() {
      break
    }
    let text = match event.item() {
      Assistant(message) => Some(message.content())
      Terminal(Finished(message)) => Some(message)
      _ => None
    }
    if text is Some(content) {
      for part in @workspace_file_ref.markdown_parts(content) {
        if budget.exhausted() {
          break
        }
        if part is File(reference) &&
          reference.artifact &&
          reference.extension is Some("html" | "htm" | "svg") &&
          !files.contains(reference.path) {
          budget.references_examined += 1
          let normalized = reference.normalized_path()
          let (is_session_artifact, artifact_location) = match
            @workspace_file_ref.classify_export_artifact_path(normalized) {
            SessionArtifact(location) => (true, Some(location))
            InvalidSessionArtifact => continue
            WorkspacePath => (false, None)
          }
          let (ns_key, read_root, read_path, legacy_rel) = match
            artifact_location {
            Some(SessionArtifact(name)) => {
              let validated = self.validate_session_artifact_path(
                session,
                SessionArtifact(name),
              ) catch {
                _ => None
              }
              (
                Some("artifacts/" + name),
                validated.map(pair => pair.0),
                validated.map(pair => pair.1).unwrap_or(name),
                None,
              )
            }
            Some(LegacyScratchArtifact(rel)) => {
              let validated = self.validate_session_artifact_path(
                session,
                LegacyScratchArtifact(rel),
              ) catch {
                _ => None
              }
              (
                Some("scratch/artifact/" + rel),
                validated.map(pair => pair.0),
                validated.map(pair => pair.1).unwrap_or(rel),
                Some(rel),
              )
            }
            None =>
              (
                None,
                checkout.map(path => path.resource_path()),
                normalized,
                None,
              )
          }
          if ns_key is Some(key) {
            if restored_by_canonical.get(key) is Some(cached) {
              if cached is Some(existing) {
                let (entry_json, entry_html) = ExportArtifactBudget::entry_cost(
                  reference.path,
                  existing.val_json,
                  existing.val_html_extra,
                )
                let (w_json, w_html) = if files.is_empty() {
                  (wrapper_json, wrapper_html)
                } else {
                  (0L, 0L)
                }
                if budget.can_fit(w_json + entry_json, w_html + entry_html) {
                  budget.charge(w_json + entry_json, w_html + entry_html)
                  files[reference.path] = existing.content
                }
              }
              continue
            }
            let folded = @session_import.ascii_lower_path(key)
            if (
                restored_folded_files.get(folded) is Some(other) && other != key
              ) ||
              restored_folded_dirs.contains(folded) {
              restored_by_canonical[key] = None
              continue
            }
            if legacy_rel is Some(rel) {
              let parts = rel.split("/").collect()
              let mut prefix = "scratch/artifact"
              let mut conflict = false
              for i in 0..<(parts.length() - 1) {
                let segment = @session_import.ascii_lower_path(
                  parts[i].to_owned(),
                )
                prefix = "\{prefix}/\{segment}"
                if restored_folded_files.contains(prefix) {
                  conflict = true
                  break
                }
              }
              if conflict {
                restored_by_canonical[key] = None
                continue
              }
            }
            if budget.restored_files >= @session_import.MaxArtifactFiles {
              continue
            }
          } else {
            if workspace_by_canonical.get(normalized) is Some(cached) {
              if cached is Some(existing) {
                let (entry_json, entry_html) = ExportArtifactBudget::entry_cost(
                  reference.path,
                  existing.val_json,
                  existing.val_html_extra,
                )
                let (w_json, w_html) = if files.is_empty() {
                  (wrapper_json, wrapper_html)
                } else {
                  (0L, 0L)
                }
                if budget.can_fit(w_json + entry_json, w_html + entry_html) {
                  budget.charge(w_json + entry_json, w_html + entry_html)
                  files[reference.path] = existing.content
                }
              }
              continue
            }
            if budget.workspace_files >= @session_import.MaxArtifactFiles {
              continue
            }
          }
          let max_read = budget.max_next_raw_bytes(is_session_artifact)
          if max_read <= 0 {
            continue
          }
          guard read_root is Some(root) else {
            if ns_key is Some(key) {
              restored_by_canonical[key] = None
            } else {
              workspace_by_canonical[normalized] = None
            }
            continue
          }
          budget.candidates_checked += 1
          let (loaded, bytes_read) = @files.read_utf8_capped(
            root, read_path, max_read,
          ) catch {
            _ => {
              if ns_key is Some(key) {
                restored_by_canonical[key] = None
              } else {
                workspace_by_canonical[normalized] = None
              }
              continue
            }
          }
          budget.bytes_read += bytes_read
          guard loaded is Some(content) else {
            if ns_key is Some(key) {
              restored_by_canonical[key] = None
            } else {
              workspace_by_canonical[normalized] = None
            }
            continue
          }
          let byte_len = @utf8.encode(content).length().to_int64()
          if content.contains_char('\u{0}') ||
            byte_len > @session_import.MaxArtifactBytes.to_int64() {
            if ns_key is Some(key) {
              restored_by_canonical[key] = None
            } else {
              workspace_by_canonical[normalized] = None
            }
            continue
          }
          let (val_json, val_html_extra) = double_json_escaped_cost(content)
          let (entry_json, entry_html) = ExportArtifactBudget::entry_cost(
            reference.path,
            val_json,
            val_html_extra,
          )
          let (w_json, w_html) = if files.is_empty() {
            (wrapper_json, wrapper_html)
          } else {
            (0L, 0L)
          }
          let total_json = w_json + entry_json
          let total_html = w_html + entry_html
          if !budget.can_fit(total_json, total_html) {
            if ns_key is Some(key) {
              restored_by_canonical[key] = None
            } else {
              workspace_by_canonical[normalized] = None
            }
            continue
          }
          let cached_entry : CachedExportArtifact = {
            content,
            val_json,
            val_html_extra,
          }
          if ns_key is Some(key) {
            if budget.restored_bytes + byte_len >
              @session_import.MaxArtifactsTotalBytes.to_int64() {
              restored_by_canonical[key] = None
              continue
            }
            if legacy_rel is Some(rel) {
              let parts = rel.split("/").collect()
              let mut prefix = "scratch/artifact"
              for i in 0..<(parts.length() - 1) {
                let segment = @session_import.ascii_lower_path(
                  parts[i].to_owned(),
                )
                prefix = "\{prefix}/\{segment}"
                restored_folded_dirs[prefix] = ()
              }
            }
            restored_folded_files[@session_import.ascii_lower_path(key)] = key
            restored_by_canonical[key] = Some(cached_entry)
            budget.restored_files += 1
            budget.restored_bytes += byte_len
          } else {
            if budget.workspace_bytes + byte_len >
              @session_import.MaxArtifactsTotalBytes.to_int64() {
              workspace_by_canonical[normalized] = None
              continue
            }
            workspace_by_canonical[normalized] = Some(cached_entry)
            budget.workspace_files += 1
            budget.workspace_bytes += byte_len
          }
          budget.charge(total_json, total_html)
          files[reference.path] = content
        }
      }
    }
  }
  files
}

///|
/// One current or archived OpenSeek conversation rendered as the standalone
/// HTML visualizer plus its embedded dataset. The supplied shell and bundle
/// are the host build's packaged `viz_app` assets, so the document carries the
/// parser that matches this application.
pub struct ConversationExport {
  html : String
  json : String
}

///|
/// Read the records once so both files describe the same conversation even
/// when another turn is running while the user exports it.
pub async fn ConversationExport::capture(
  manager : EngineManager,
  payload : @protocol.SessionExportPayload,
  shell_html : String,
  bundle_js : String,
  max_multipart_bytes? : Int32,
) -> ConversationExport {
  let request = SessionExport::SessionExport(manager, payload)
  let sessions = request.sessions(shell_html, bundle_js, max_multipart_bytes?)
  let exporter = @viz_export.StandaloneExport(shell_html, bundle_js)
  ConversationExport(exporter, sessions)
}
