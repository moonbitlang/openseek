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
const ExportJsonArtifactCap : Int32 = 15 * 1024 * 1024

///|
priv struct ExportArtifactBudget {
  mut restored_files : Int32
  mut restored_bytes : Int32
  mut workspace_files : Int32
  mut workspace_bytes : Int32
  mut json_bytes_remaining : Int32
}

///|
fn ExportArtifactBudget::new(events_bytes : Int32) -> ExportArtifactBudget {
  let remaining = ExportJsonArtifactCap - events_bytes
  {
    restored_files: 0,
    restored_bytes: 0,
    workspace_files: 0,
    workspace_bytes: 0,
    json_bytes_remaining: if remaining > 0 {
      remaining
    } else {
      0
    },
  }
}

///|
fn ExportArtifactBudget::double_json_entry_bytes(
  key : String,
  content : String,
) -> Int32 {
  let escaped_key = Json::string(Json::string(key).stringify()).stringify()
  let escaped_val = Json::string(Json::string(content).stringify()).stringify()
  @utf8.encode(escaped_key).length() + @utf8.encode(escaped_val).length() + 16
}

///|
/// Freeze this conversation and its direct subruns into the visualizer's
/// standalone data entries. Record movement is blocked only while the files
/// are read; the native save dialog opens after this method returns.
async fn SessionExport::sessions(
  self : SessionExport,
) -> Array[@viz_export.Session] {
  let record_guard = self.manager.begin_record_read(self.session)
  defer self.manager.end_record_read(self.session, record_guard)
  let family = @session_store.family_in(self.root, self.session) catch {
    error => raise EngineError("session export failed: \{error}")
  }
  let entries : Array[(String, String)] = []
  let mut events_bytes = 0
  for entry_id in family {
    if !self.includes(entry_id) {
      continue
    }
    let events = @session_record.read_text(self.root, entry_id) catch {
      error => raise EngineError("session export failed: \{error}")
    }
    events_bytes += @utf8.encode(
      Json::string(Json::string(events).stringify()).stringify(),
    ).length()
    entries.push((entry_id, events))
  }
  let budget = ExportArtifactBudget::new(events_bytes)
  let sessions : Array[@viz_export.Session] = []
  for entry in entries {
    let (entry_id, events) = entry
    let key = "session-\{sessions.length()}"
    sessions.push(
      Session(
        key~,
        id=entry_id,
        root=self.root.to_string(),
        root_label=self.workspace.to_path().basename().to_owned(),
        is_marker=true,
        // The standalone export does not sort a catalog of unrelated sessions;
        // omit the live server's cosmetic last-active timestamp and avoid an
        // unrelated filesystem stat in the export path.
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
async fn SessionExport::artifacts(
  self : SessionExport,
  session : String,
  events : String,
  budget : ExportArtifactBudget,
) -> Map[String, String] {
  let files : Map[String, String] = Map([])
  let restored_by_canonical : Map[String, String] = Map([])
  let restored_folded_files : Map[String, String] = Map([])
  let restored_folded_dirs : Map[String, Unit] = Map([])
  let workspace_by_canonical : Map[String, String] = Map([])
  let checkout = Some(@worktree.run_dir(self.workspace, self.session)) catch {
    _ => None
  }
  for event in @session_log.parse_events(events).events {
    let text = match event.item() {
      Assistant(message) => Some(message.content())
      Terminal(Finished(message)) => Some(message)
      _ => None
    }
    if text is Some(content) {
      for part in @workspace_file_ref.markdown_parts(content) {
        if part is File(reference) &&
          reference.artifact &&
          reference.extension is Some("html" | "htm" | "svg") &&
          !files.contains(reference.path) {
          let normalized = reference.normalized_path()
          let is_session_artifact = reference.artifact_path() is Some(_)
          let artifact_rel = if is_session_artifact {
            match @session_import.valid_session_artifact_rel(normalized) {
              Some(rel) => Some(rel)
              None => continue
            }
          } else {
            None
          }
          if artifact_rel is Some(rel) {
            if restored_by_canonical.get(rel) is Some(existing) {
              let entry_cost = ExportArtifactBudget::double_json_entry_bytes(
                reference.path,
                existing,
              )
              if entry_cost <= budget.json_bytes_remaining {
                budget.json_bytes_remaining -= entry_cost
                files[reference.path] = existing
              }
              continue
            }
            let folded = @session_import.ascii_lower_path(rel)
            if (
                restored_folded_files.get(folded) is Some(other) && other != rel
              ) ||
              restored_folded_dirs.contains(folded) {
              continue
            }
            let parts = rel.split("/").collect()
            let mut prefix = ""
            let mut conflict = false
            for i in 0..<(parts.length() - 1) {
              let segment = @session_import.ascii_lower_path(
                parts[i].to_owned(),
              )
              prefix = if prefix.is_empty() {
                segment
              } else {
                "\{prefix}/\{segment}"
              }
              if restored_folded_files.contains(prefix) {
                conflict = true
                break
              }
            }
            if conflict {
              continue
            }
            if budget.restored_files >= @session_import.MaxArtifactFiles {
              continue
            }
          } else {
            if workspace_by_canonical.get(normalized) is Some(existing) {
              let entry_cost = ExportArtifactBudget::double_json_entry_bytes(
                reference.path,
                existing,
              )
              if entry_cost <= budget.json_bytes_remaining {
                budget.json_bytes_remaining -= entry_cost
                files[reference.path] = existing
              }
              continue
            }
            if budget.workspace_files >= @session_import.MaxArtifactFiles {
              continue
            }
          }
          let root = if is_session_artifact {
            Some(self.root.join("sessions").join(session).resource_path())
          } else {
            checkout.map(path => path.resource_path())
          }
          guard root is Some(root) else { continue }
          let reply = @files.read_file({
            root: Some(root),
            path: normalized,
            max_bytes: Some(@session_import.MaxArtifactBytes),
          }) catch {
            _ => continue
          }
          if reply is Content(content~, ..) {
            if content.contains_char('\u{0}') {
              continue
            }
            let byte_len = @utf8.encode(content).length()
            if byte_len > @session_import.MaxArtifactBytes {
              continue
            }
            let entry_cost = ExportArtifactBudget::double_json_entry_bytes(
              reference.path,
              content,
            )
            if entry_cost > budget.json_bytes_remaining {
              continue
            }
            if artifact_rel is Some(rel) {
              if budget.restored_bytes + byte_len >
                @session_import.MaxArtifactsTotalBytes {
                continue
              }
              let parts = rel.split("/").collect()
              let mut prefix = ""
              for i in 0..<(parts.length() - 1) {
                let segment = @session_import.ascii_lower_path(
                  parts[i].to_owned(),
                )
                prefix = if prefix.is_empty() {
                  segment
                } else {
                  "\{prefix}/\{segment}"
                }
                restored_folded_dirs[prefix] = ()
              }
              restored_folded_files[@session_import.ascii_lower_path(rel)] = rel
              restored_by_canonical[rel] = content
              budget.restored_files += 1
              budget.restored_bytes += byte_len
            } else {
              if budget.workspace_bytes + byte_len >
                @session_import.MaxArtifactsTotalBytes {
                continue
              }
              workspace_by_canonical[normalized] = content
              budget.workspace_files += 1
              budget.workspace_bytes += byte_len
            }
            budget.json_bytes_remaining -= entry_cost
            files[reference.path] = content
          }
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
) -> ConversationExport {
  let request = SessionExport::SessionExport(manager, payload)
  let sessions = request.sessions()
  let exporter = @viz_export.StandaloneExport(shell_html, bundle_js)
  ConversationExport(exporter, sessions)
}
