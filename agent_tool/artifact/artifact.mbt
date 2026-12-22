///|
/// Maximum size of a single published session artifact (20 MiB).
pub const MaxArtifactFileBytes : Int32 = 20 * 1024 * 1024

///|
/// Maximum size of an inline HTML/SVG preview in the transcript iframe (8 MiB).
/// Larger HTML/SVG artifacts are still publishable as downloadable file cards.
pub const InlinePreviewLimitBytes : Int32 = 8 * 1024 * 1024

///|
/// Maximum number of published artifacts in one session.
pub const MaxSessionArtifactFiles : Int32 = 64

///|
/// Maximum aggregate byte budget across all published artifacts in one session.
pub const MaxSessionArtifactBytes : Int64 = 64L * 1024L * 1024L

///|
/// Maximum UTF-8 byte size returned by `artifact(action="read")`.
pub const MaxArtifactReadBytes : Int32 = 1024 * 1024

///|
/// Tool definition for `artifact`: the single managed gatekeeper for the
/// session's durable, flat `artifacts/` directory.
///
/// The physical `artifacts_dir` is intentionally hidden from prompts and
/// general file-writing tools. Models and PTC scripts publish immutable
/// deliverables (interactive HTML/SVG pages, charts, presentations, PDFs,
/// spreadsheets, images, or other session outputs) via `publish`, inspect what
/// exists via `list`, read UTF-8 text artifacts via `read`, and stage binary
/// or large artifacts into `scratch/` via `copy_to_scratch` for editing.
pub fn definition(
  artifacts_dir~ : String,
  workspace_root~ : String = ".",
  scratch_dir? : String,
) -> @agent_tool.AgentToolDefinition {
  let mutex = @async.Mutex()
  AgentToolDefinition(
    name="artifact",
    program_callable=true,
    description=(
      // language = markdown
      #|Publish, list, read, or stage durable session artifacts (interactive HTML/SVG
      #|answers, charts, presentations, PDFs, documents, images, and other deliverables
      #|that belong to this conversation rather than the workspace Git tree).
      #|Artifacts live in a managed flat namespace referenced as `artifact/<name>` and
      #|are immutable: choose a new versioned filename (e.g. `dashboard-v2.html` or
      #|`deck-v2.pptx`) for revisions. Keep temporary scripts, sources, and build
      #|directories in session scratch, and use this tool to publish finished files.
    ),
    schema=JsonSchema({
      "type": "object",
      "properties": {
        "action": {
          "type": "string",
          "enum": ["publish", "list", "read", "copy_to_scratch"],
          "description": "Operation to perform on this session's durable artifacts.",
        },
        "name": {
          "type": "string",
          "description": "Flat single filename without directories, path separators, or leading dot (e.g. 'dashboard-v1.html', 'report-v1.pptx'). Required for publish, read, and copy_to_scratch.",
        },
        "content": {
          "type": "string",
          "description": "UTF-8 text content to publish directly (for publish; mutually exclusive with from_path).",
        },
        "from_path": {
          "type": "string",
          "description": "Existing regular file inside session scratch or workspace to publish into artifacts (for publish; mutually exclusive with content).",
        },
        "dest": {
          "type": "string",
          "description": "Relative destination path inside session scratch for copy_to_scratch (defaults to name).",
        },
        "overwrite": {
          "type": "boolean",
          "description": "Whether copy_to_scratch may overwrite an existing file in scratch (default false).",
        },
      },
      "required": ["action"],
    }),
    execute=Async(arguments => {
      mutex.acquire()
      defer mutex.release()
      execute_artifact(arguments, artifacts_dir~, workspace_root~, scratch_dir?)
    }),
  )
}

///|
priv enum Action {
  Publish(name~ : String, source~ : PublishSource)
  List
  Read(name~ : String)
  CopyToScratch(name~ : String, dest~ : String, overwrite~ : Bool)
}

///|
priv enum PublishSource {
  InlineContent(String)
  FromPath(String)
}

///|
fn decode_action(arguments : Json) -> Action raise {
  guard arguments is Object(fields) else {
    fail("arguments must be a JSON object")
  }
  guard fields.get("action") is Some(String(action)) else {
    fail("missing string field 'action'")
  }
  fn required_name() -> String raise {
    match fields.get("name") {
      Some(String(name)) => validate_artifact_name(name)
      _ => fail("'name' must be a non-empty flat filename string")
    }
  }

  match action {
    "publish" => {
      let name = required_name()
      let content = match fields.get("content") {
        None | Some(Null) => None
        Some(String(text)) => Some(text)
        Some(_) => fail("'content' must be a string")
      }
      let from_path = match fields.get("from_path") {
        None | Some(Null) => None
        Some(String(path)) if !path.trim().is_empty() =>
          Some(path.trim().to_owned())
        Some(_) => fail("'from_path' must be a non-empty string")
      }
      match (content, from_path) {
        (Some(text), None) => Publish(name~, source=InlineContent(text))
        (None, Some(path)) => Publish(name~, source=FromPath(path))
        (Some(_), Some(_)) =>
          fail("supply either 'content' or 'from_path', not both")
        (None, None) => fail("publish requires either 'content' or 'from_path'")
      }
    }
    "list" => List
    "read" => Read(name=required_name())
    "copy_to_scratch" => {
      let name = required_name()
      let dest = match fields.get("dest") {
        None | Some(Null) => name
        Some(String(path)) => validate_scratch_dest(path)
        Some(_) => fail("'dest' must be a relative path string")
      }
      let overwrite = match fields.get("overwrite") {
        None | Some(Null) => false
        Some(True) => true
        Some(False) => false
        Some(_) => fail("'overwrite' must be a boolean")
      }
      CopyToScratch(name~, dest~, overwrite~)
    }
    other =>
      fail(
        "unknown action '\{other}'; expected publish, list, read, or copy_to_scratch",
      )
  }
}

///|
/// Validate a single-segment, flat, cross-platform-safe artifact filename using
/// the shared `workspace_file_ref` contract.
pub fn validate_artifact_name(name : String) -> String raise {
  guard @workspace_file_ref.is_valid_flat_artifact_name(name) else {
    if name.is_empty() {
      fail("artifact name must not be empty")
    }
    if name.trim().length() != name.length() {
      fail(
        "artifact name must not have leading or trailing whitespace: '\{name}'",
      )
    }
    if @utf8.encode(name).length() >
      @workspace_file_ref.MaxFlatArtifactNameBytes {
      fail("artifact name exceeds 128 UTF-8 bytes")
    }
    if @workspace_file_ref.is_windows_reserved_name(name) {
      fail("artifact name uses a reserved device name: '\{name}'")
    }
    if name.has_prefix(".") || name.has_suffix(".") || name.has_suffix(" ") {
      fail(
        "artifact name must be a non-hidden flat filename without trailing dots: '\{name}'",
      )
    }
    fail(
      "artifact name must be a single portable flat filename without path separators or unsafe characters: '\{name}'",
    )
  }
  name
}

///|
fn ascii_lower(value : String) -> String {
  let out = StringBuilder()
  for ch in value {
    if ch >= 'A' && ch <= 'Z' {
      out.write_char((ch.to_int() + 32).unsafe_to_char())
    } else {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
fn validate_scratch_dest(dest : String) -> String raise {
  let trimmed = dest.trim().to_owned()
  guard !trimmed.is_empty() else {
    fail("'dest' must be a non-empty relative path inside session scratch")
  }
  guard !trimmed.has_prefix("/") &&
    !trimmed.has_prefix("\\") &&
    !trimmed.has_prefix("~") &&
    !trimmed.has_suffix("/") &&
    !trimmed.has_suffix("\\") &&
    !@path.Path(trimmed).is_absolute() else {
    fail("'dest' must be a relative file path inside session scratch")
  }
  for ch in trimmed {
    let code = ch.to_int()
    if ch is ('\\' | ':' | '\u{0}') || code < 0x20 || code == 0x7f {
      fail(
        "'dest' contains unsupported characters or path separators: '\{trimmed}'",
      )
    }
  }
  let parts : Array[String] = [
    for part in trimmed.split("/") => part.to_owned()
  ]
  guard !parts.is_empty() && !parts.any(part => part is ("" | "." | "..")) else {
    fail("'dest' must not contain empty, '.', or '..' path segments")
  }
  guard parts[0] != ".git" && parts[0] != ".worktrees" else {
    fail("'dest' must not target git or worktree bookkeeping: '\{trimmed}'")
  }
  for part in parts {
    if @workspace_file_ref.has_unsafe_filename_chars(part) ||
      @workspace_file_ref.is_windows_reserved_name(part) {
      fail("'dest' contains an unsafe or reserved path segment: '\{part}'")
    }
  }
  trimmed
}

///|
fn trim_trailing_path_separators(path : String, windows~ : Bool) -> String {
  let mut end = path.length()
  while end > 1 {
    let ch = path[end - 1]
    if ch == '/' || (windows && ch == '\\') {
      if windows &&
        end == 3 &&
        (
          (path[0] >= 'a' && path[0] <= 'z') ||
          (path[0] >= 'A' && path[0] <= 'Z')
        ) &&
        path[1] == ':' {
        break
      }
      end -= 1
    } else {
      break
    }
  }
  path.exact_view(end~).to_owned()
}

///|
fn push_scrub_variant(candidates : Array[String], value : String) -> Unit {
  if value.is_empty() || value == "/" || value == "\\" || value == "\\\\" {
    return
  }
  if !candidates.contains(value) {
    candidates.push(value)
  }
  let escaped = value.escape(quote=false)
  if !escaped.is_empty() &&
    escaped != "/" &&
    escaped != "\\" &&
    escaped != "\\\\" &&
    !candidates.contains(escaped) {
    candidates.push(escaped)
  }
}

///|
fn push_scrub_variants(
  candidates : Array[String],
  raw : String,
  windows~ : Bool,
) -> Unit {
  if raw.is_empty() {
    return
  }
  let trimmed = trim_trailing_path_separators(raw, windows~)
  for base in [raw, trimmed] {
    push_scrub_variant(candidates, base)
    if windows {
      push_scrub_variant(candidates, base.replace_all(old="\\", new="/"))
      push_scrub_variant(candidates, base.replace_all(old="/", new="\\"))
    }
  }
}

///|
async fn scrub_artifacts_dir(
  message : String,
  artifacts_dir~ : String,
) -> String noraise {
  let windows = @async.platform is Windows
  let candidates : Array[String] = []
  push_scrub_variants(candidates, artifacts_dir, windows~)
  let trimmed = trim_trailing_path_separators(artifacts_dir, windows~)
  let real = @fs.realpath(artifacts_dir) catch { _ => "" }
  push_scrub_variants(candidates, real, windows~)
  if @workspace_path.parent_dir(trimmed) is Some(parent) {
    let parent_real = try {
      let resolved_parent = @fs.realpath(parent)
      @workspace_path.join_child(
        resolved_parent,
        @workspace_path.path_basename(trimmed),
      )
    } catch {
      _ => ""
    }
    push_scrub_variants(candidates, parent_real, windows~)
  }
  candidates.sort_by((a, b) => b.length().compare(a.length()))
  let mut out = message
  for needle in candidates {
    out = out.replace_all(old=needle, new="<artifacts>")
  }
  out
}

///|
async fn execute_artifact(
  arguments : Json,
  artifacts_dir~ : String,
  workspace_root~ : String,
  scratch_dir? : String,
) -> @agent_tool.ToolAction {
  let action = decode_action(arguments) catch {
    error => {
      let msg = scrub_artifacts_dir(
        @tool_error.failure_message("\{error}"),
        artifacts_dir~,
      )
      return @agent_tool.respond(
        "error: artifact requires \{msg}",
        is_error=true,
        brief="artifact invalid arguments",
      )
    }
  }
  match action {
    Publish(name~, source~) =>
      publish_artifact(
        artifacts_dir~,
        workspace_root~,
        scratch_dir?,
        name~,
        source~,
      ) catch {
        error => {
          let msg = scrub_artifacts_dir(
            @tool_error.failure_message("\{error}"),
            artifacts_dir~,
          )
          @agent_tool.respond(
            "error publishing artifact '\{name}': \{msg}",
            is_error=true,
            brief=@agent_tool.brief_line("artifact publish \{name} failed"),
          )
        }
      }
    List =>
      list_artifacts(artifacts_dir~) catch {
        error => {
          let msg = scrub_artifacts_dir(
            @tool_error.failure_message("\{error}"),
            artifacts_dir~,
          )
          @agent_tool.respond(
            "error listing artifacts: \{msg}",
            is_error=true,
            brief="artifact list failed",
          )
        }
      }
    Read(name~) =>
      read_artifact(artifacts_dir~, name~) catch {
        error => {
          let msg = scrub_artifacts_dir(
            @tool_error.failure_message("\{error}"),
            artifacts_dir~,
          )
          @agent_tool.respond(
            "error reading artifact '\{name}': \{msg}",
            is_error=true,
            brief=@agent_tool.brief_line("artifact read \{name} failed"),
          )
        }
      }
    CopyToScratch(name~, dest~, overwrite~) =>
      copy_artifact_to_scratch(
        artifacts_dir~,
        scratch_dir?,
        name~,
        dest~,
        overwrite~,
      ) catch {
        error => {
          let msg = scrub_artifacts_dir(
            @tool_error.failure_message("\{error}"),
            artifacts_dir~,
          )
          @agent_tool.respond(
            "error staging artifact '\{name}' to scratch: \{msg}",
            is_error=true,
            brief=@agent_tool.brief_line(
              "artifact copy_to_scratch \{name} failed",
            ),
          )
        }
      }
  }
}

///|
async fn entry_exists_no_follow(path : String) -> Bool {
  let _ = @fs.kind(path, follow_symlink=false) catch {
    @os_error.OsError(NotFound, ..) => return false
    error => raise error
  }
  true
}

///|
async fn ensure_artifacts_dir(artifacts_dir : String) -> String {
  let dir = trim_trailing_path_separators(
    artifacts_dir,
    windows=@async.platform is Windows,
  )
  let exists = entry_exists_no_follow(dir) catch {
    _ => fail("cannot access artifacts directory")
  }
  if !exists {
    @fs.mkdir(dir, recursive=true, permission=0o700) catch {
      _ => fail("cannot create artifacts directory")
    }
  }
  let kind = @fs.kind(dir, follow_symlink=false) catch {
    _ => fail("cannot inspect artifacts directory")
  }
  guard kind is Directory else {
    fail("artifacts directory is not a regular directory")
  }
  @fs.realpath(dir) catch {
    _ => fail("cannot resolve artifacts directory")
  }
}

///|
async fn existing_artifacts_dir(artifacts_dir : String) -> String? {
  let dir = trim_trailing_path_separators(
    artifacts_dir,
    windows=@async.platform is Windows,
  )
  let exists = entry_exists_no_follow(dir) catch {
    _ => fail("cannot access artifacts directory")
  }
  if !exists {
    return None
  }
  let kind = @fs.kind(dir, follow_symlink=false) catch {
    _ => fail("cannot inspect artifacts directory")
  }
  guard kind is Directory else {
    fail("artifacts directory is not a regular directory")
  }
  let real = @fs.realpath(dir) catch {
    _ => fail("cannot resolve artifacts directory")
  }
  Some(real)
}

///|
async fn read_regular_bounded(
  path : String,
  max_bytes : Int32,
  label~ : String,
  oversize_message? : String,
) -> Bytes {
  fn oversize() -> String {
    match oversize_message {
      Some(msg) => msg
      None => "\{label} exceeds the \{max_bytes} byte limit"
    }
  }
  guard @fs.kind(path, follow_symlink=false) is Regular else {
    fail(
      "\{label} must be a regular file (symlinks and directories are refused)",
    )
  }
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  guard file.kind() is Regular else { fail("\{label} must be a regular file") }
  let size = file.size()
  guard size <= max_bytes.to_int64() else { fail(oversize()) }
  // Allocate only what we need plus 1 sentinel byte in case the file grows
  // concurrently while reading, still capped at max_bytes + 1.
  let initial = if size <= 0L { 4096 } else { size.to_int() + 1 }
  let cap = if initial > max_bytes + 1 { max_bytes + 1 } else { initial }
  let buf = Buffer(capacity=cap)
  let chunk = FixedArray::make(65536, b'\x00')
  let mut total = 0
  for ;; {
    let remaining = max_bytes + 1 - total
    guard remaining > 0 else { fail(oversize()) }
    let want = if remaining < chunk.length() {
      remaining
    } else {
      chunk.length()
    }
    let n = file.read_into(chunk.mut_view(end=want))
    if n == 0 {
      break
    }
    total += n
    guard total <= max_bytes else { fail(oversize()) }
    buf.write_bytesview(Bytes::from_array(chunk[:n]))
  }
  buf.to_bytes()
}

///|
async fn resolve_publish_source_bytes(
  source : PublishSource,
  workspace_root~ : String,
  scratch_dir? : String,
  existing_artifacts? : String,
) -> Bytes {
  match source {
    InlineContent(text) => {
      let bytes = @utf8.encode(text)
      guard bytes.length() <= MaxArtifactFileBytes else {
        fail("artifact exceeds the 20 MiB single-file limit")
      }
      bytes
    }
    FromPath(raw_source) => {
      guard !raw_source.contains("\u{0}") else {
        fail("from_path must not contain NUL bytes")
      }
      let resolved = @workspace_path.resolve(workspace_root, raw_source)
      guard @fs.kind(resolved, follow_symlink=false) is Regular else {
        fail(
          "from_path must name an existing regular file (symlinks and directories are not allowed): \{raw_source}",
        )
      }
      let real_source = @fs.realpath(resolved)
      if existing_artifacts is Some(canon_artifacts) {
        guard !@workspace_path.is_under_workspace_root(
          canon_artifacts, real_source,
        ) else {
          fail(
            "from_path must reference a file in session scratch or workspace, not inside artifacts",
          )
        }
      }
      let allowed_workspace = try {
        let real_ws = @fs.realpath(
          if workspace_root == "" {
            "."
          } else {
            workspace_root
          },
        )
        @workspace_path.is_under_workspace_root(real_ws, real_source)
      } catch {
        _ => false
      }
      let allowed_scratch = match scratch_dir {
        Some(scratch) =>
          try {
            let real_scratch = @fs.realpath(scratch)
            @workspace_path.is_under_workspace_root(real_scratch, real_source)
          } catch {
            _ => false
          }
        None => false
      }
      guard allowed_workspace || allowed_scratch else {
        fail(
          "from_path must stay inside session scratch or workspace: \{raw_source}",
        )
      }
      read_regular_bounded(
        real_source,
        MaxArtifactFileBytes,
        label="source file",
      )
    }
  }
}

///|
priv struct ArtifactEntry {
  name : String
  bytes : Int64
}

///|
async fn scan_artifacts(canon_artifacts : String) -> Array[ArtifactEntry] {
  let entries : Array[ArtifactEntry] = []
  for name in @fs.readdir(canon_artifacts, include_hidden=true) {
    if name.has_prefix(".") {
      continue
    }
    let path = @workspace_path.join_child(canon_artifacts, name)
    let kind = @fs.kind(path, follow_symlink=false) catch {
      @os_error.OsError(NotFound, ..) => continue
      error => raise error
    }
    match kind {
      Regular => {
        let bytes = @fs.file_size(path) catch {
          @os_error.OsError(NotFound, ..) => continue
          error => raise error
        }
        entries.push({ name, bytes, })
      }
      _ => ()
    }
  }
  entries.sort_by((a, b) => a.name.lexical_compare(b.name))
  entries
}

///|
fn is_inline_preview_extension(name : String) -> Bool {
  let lower = name.to_lower()
  lower.has_suffix(".html") ||
  lower.has_suffix(".htm") ||
  lower.has_suffix(".svg")
}

///|
async fn publish_artifact(
  artifacts_dir~ : String,
  workspace_root~ : String,
  scratch_dir? : String,
  name~ : String,
  source~ : PublishSource,
) -> @agent_tool.ToolAction {
  let existing_dir = existing_artifacts_dir(artifacts_dir)
  if existing_dir is Some(canon) {
    let existing_target = @workspace_path.join_child(canon, name)
    guard !entry_exists_no_follow(existing_target) else {
      fail(
        "artifact '\{name}' already exists; artifacts are immutable, so publish a new versioned filename (e.g. append -v2 before the extension)",
      )
    }
  }
  let bytes = resolve_publish_source_bytes(
    source,
    workspace_root~,
    scratch_dir?,
    existing_artifacts?=existing_dir,
  )
  let existing = match existing_dir {
    Some(canon) => scan_artifacts(canon)
    None => []
  }
  let folded_name = ascii_lower(name)
  for entry in existing {
    if ascii_lower(entry.name) == folded_name {
      fail(
        "artifact '\{name}' conflicts with existing artifact '\{entry.name}' (artifact names must be unique case-insensitively); publish a new versioned filename",
      )
    }
  }
  guard existing.length() + 1 <= MaxSessionArtifactFiles else {
    fail(
      "session artifact count limit reached (max \{MaxSessionArtifactFiles} files)",
    )
  }
  let mut total_bytes : Int64 = 0L
  for entry in existing {
    total_bytes += entry.bytes
  }
  guard total_bytes + bytes.length().to_int64() <= MaxSessionArtifactBytes else {
    fail("session artifact total size limit exceeded (max 64 MiB)")
  }
  // Only materialize artifacts_dir after all source and quota checks succeed.
  let canon_artifacts = ensure_artifacts_dir(artifacts_dir)
  let target = @workspace_path.join_child(canon_artifacts, name)
  guard !entry_exists_no_follow(target) else {
    fail(
      "artifact '\{name}' already exists; artifacts are immutable, so publish a new versioned filename (e.g. append -v2 before the extension)",
    )
  }
  @atomic_file.write_atomic(
    target,
    file => file.write(bytes),
    replace=false,
    permission=0o600,
    before_commit=() => {
      if entry_exists_no_follow(target) {
        fail(
          "artifact '\{name}' already exists; publish a new versioned filename",
        )
      }
    },
  )
  let reference = "artifact/\{name}"
  let inline_eligible = is_inline_preview_extension(name)
  let inline_preview = inline_eligible &&
    bytes.length() <= InlinePreviewLimitBytes
  let fence = if inline_preview {
    "```openseek-file artifact\n\{reference}\n```"
  } else {
    "```openseek-file\n\{reference}\n```"
  }
  let note = if inline_eligible && !inline_preview {
    "\nNote: this HTML/SVG exceeds the 8 MiB inline iframe limit and will render as a downloadable file card."
  } else if !inline_eligible && is_excerpt_preview_eligible(name) {
    "\nTo embed a focused inline excerpt in your reply, see `guide:presentation` (`openseek-file view`)."
  } else {
    ""
  }
  let summary = "ok: published \{reference} (\{bytes.length()} bytes).\{note}\nReference in your answer with:\n\{fence}"
  let data : Json = {
    "action": "publish",
    "name": name,
    "reference": reference,
    "bytes": Json(bytes.length().to_double()),
    "inline_preview": inline_preview,
  }
  @agent_tool.respond(
    summary,
    brief=@agent_tool.brief_line("artifact publish \{name}"),
    data~,
  )
}

///|
fn is_excerpt_preview_eligible(name : String) -> Bool {
  guard @workspace_file_ref.parse(
      @workspace_file_ref.FenceLanguage,
      "artifact/\{name}",
      closed=true,
    )
    is Some(file) else {
    return false
  }
  let ext = file.extension.unwrap_or("").to_lower()
  if ext
    is ("docx"
    | "xlsx"
    | "pptx"
    | "pdf"
    | "png"
    | "jpg"
    | "jpeg"
    | "webp"
    | "gif"
    | "csv"
    | "tsv"
    | "mdx") {
    return true
  }
  if ext is ("html" | "htm" | "svg") {
    return false
  }
  file.kind is (Text | Code)
}

///|
async fn list_artifacts(artifacts_dir~ : String) -> @agent_tool.ToolAction {
  let entries = match existing_artifacts_dir(artifacts_dir) {
    Some(canon) => scan_artifacts(canon)
    None => []
  }
  let rows : Array[Json] = [
    for entry in entries => {
      {
        "name": entry.name,
        "reference": "artifact/\{entry.name}",
        "bytes": Json(entry.bytes.to_double()),
      }
    }
  ]
  let text = if entries.is_empty() {
    "No published artifacts in this session."
  } else {
    let lines = [
      for entry in entries => "- artifact/\{entry.name} (\{entry.bytes} bytes)"
    ]
    lines.join("\n")
  }
  @agent_tool.respond(text, brief="artifact list (\{entries.length()})", data={
    "action": "list",
    "artifacts": Json(rows),
  })
}

///|
async fn read_artifact(
  artifacts_dir~ : String,
  name~ : String,
) -> @agent_tool.ToolAction {
  guard existing_artifacts_dir(artifacts_dir) is Some(canon) else {
    fail("artifact '\{name}' not found")
  }
  let target = @workspace_path.join_child(canon, name)
  guard entry_exists_no_follow(target) else {
    fail("artifact '\{name}' not found")
  }
  let bytes = read_regular_bounded(
    target,
    MaxArtifactReadBytes,
    label="artifact '\{name}'",
    oversize_message="artifact '\{name}' exceeds the 1 MiB text read limit; use copy_to_scratch to inspect it with tools",
  )
  let text = @utf8.decode(bytes) catch {
    _ =>
      fail(
        "artifact '\{name}' is binary (not valid UTF-8); use copy_to_scratch to inspect or edit it with tools",
      )
  }
  @agent_tool.respond(
    text,
    brief=@agent_tool.brief_line("artifact read \{name}"),
    data={
      "action": "read",
      "name": name,
      "reference": "artifact/\{name}",
      "bytes": Json(bytes.length().to_double()),
    },
  )
}

///|
async fn copy_artifact_to_scratch(
  artifacts_dir~ : String,
  scratch_dir? : String,
  name~ : String,
  dest~ : String,
  overwrite~ : Bool,
) -> @agent_tool.ToolAction {
  guard scratch_dir is Some(raw_scratch) else {
    fail(
      "copy_to_scratch is unavailable because this session has no scratch directory",
    )
  }
  let scratch = trim_trailing_path_separators(
    raw_scratch,
    windows=@async.platform is Windows,
  )
  guard existing_artifacts_dir(artifacts_dir) is Some(canon_artifacts) else {
    fail("artifact '\{name}' not found")
  }
  let source = @workspace_path.join_child(canon_artifacts, name)
  guard entry_exists_no_follow(source) else {
    fail("artifact '\{name}' not found")
  }
  let bytes = read_regular_bounded(
    source,
    MaxArtifactFileBytes,
    label="artifact '\{name}'",
  )
  if !entry_exists_no_follow(scratch) {
    @fs.mkdir(scratch, recursive=true, permission=0o700)
  }
  guard @fs.kind(scratch, follow_symlink=false) is Directory else {
    fail("session scratch directory is not a regular directory")
  }
  let canon_scratch = @fs.realpath(scratch)
  let scope = @write_scope.WriteScope::create(root=canon_scratch)
  let destination = @workspace_path.join_child(canon_scratch, dest)
  if scope.deny_reason(destination) is Some(reason) {
    fail("destination is not allowed: \{reason}")
  }
  if !overwrite && entry_exists_no_follow(destination) {
    fail(
      "scratch destination already exists: \{destination}; pass overwrite=true or choose another dest",
    )
  }
  if @workspace_path.parent_dir(destination) is Some(parent) &&
    parent != canon_scratch {
    @fs.mkdir(parent, recursive=true, allow_existing=true)
    // Re-check after creating parent directories.
    if scope.deny_reason(destination) is Some(reason) {
      fail("destination is not allowed: \{reason}")
    }
  }
  @atomic_file.write_atomic(
    destination,
    file => file.write(bytes),
    replace=overwrite,
    permission=0o600,
    before_commit=() => {
      if scope.deny_reason(destination) is Some(reason) {
        fail("destination is not allowed: \{reason}")
      }
      if !overwrite && entry_exists_no_follow(destination) {
        fail(
          "scratch destination already exists: \{destination}; pass overwrite=true or choose another dest",
        )
      }
    },
  )
  @agent_tool.respond(
    "ok: copied artifact/\{name} (\{bytes.length()} bytes) to \{destination}",
    brief=@agent_tool.brief_line("artifact copy_to_scratch \{name}"),
    data={
      "action": "copy_to_scratch",
      "name": name,
      "reference": "artifact/\{name}",
      "path": destination,
      "bytes": Json(bytes.length().to_double()),
    },
  )
}
