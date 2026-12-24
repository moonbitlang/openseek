///|
priv suberror AttachmentRefusalError {
  Refused(@protocol.AttachmentRefusal)
}

///|
impl Show for AttachmentRefusalError with fn output(self, logger) {
  let Refused(refusal) = self
  logger.write_string(refusal.fallback_message())
}

///|
fn classify_attachment_error(error : Error) -> @protocol.AttachmentRefusal {
  match error {
    Refused(refusal) => refusal
    @os_error.OsError(NotFound, ..) => NotFound
    @os_error.OsError(AccessDenied, ..) => AccessDenied
    @os_error.OsError(NotDirectory, ..) | @pathx.InvalidResourcePath => NotAFile
    other => Other("\{other}")
  }
}

///|
priv struct LoadedAttachment {
  name : String
  bytes : Bytes
  path : @pathx.Absolute?
}

///|
fn attachment_name_is_safe(name : String) -> Bool {
  !name.is_empty() &&
  name != "." &&
  name != ".." &&
  !name.contains_any(chars="/\\\u0000:")
}

///|
async fn attachment_workspace(
  session : String,
  workspace : String,
  workspaces~ : @workspaces.Registry = Registry(),
) -> @pathx.Absolute {
  guard @work_dir.resolve_in_workspace(session, ".", workspace~, workspaces~)
    is Some(root) else {
    raise Refused(WorkspaceUnavailable)
  }
  @pathx.Path(@fs.realpath(root.to_string())).resolve()
}

///|
async fn resolve_attachment_file(path : String) -> @pathx.Absolute {
  let path = @pathx.Absolute::parse_resource_path(path)
  let path = @pathx.Path(@fs.realpath(path.to_string())).resolve()
  guard @fs.kind(path.to_string()) is Regular else { raise Refused(NotAFile) }
  path
}

///|
async fn load_attachment(
  source : @protocol.AttachmentSource,
) -> LoadedAttachment {
  let loaded = match source {
    AttachmentPath(path) => {
      let path = resolve_attachment_file(path)
      let file = @fs.open(path.to_string(), mode=ReadOnly)
      defer file.close()
      guard file.kind() is Regular else { raise Refused(NotAFile) }
      let size = file.size()
      guard size <= MaxOfficeFileBytes.to_int64() else {
        raise Refused(FileTooLarge)
      }
      guard read_bounded(file, MaxOfficeFileBytes) is Some(bytes) else {
        raise Refused(FileTooLarge)
      }
      { name: path.to_path().basename().to_owned(), bytes, path: Some(path), }
    }
    AttachmentBytes(name~, data_base64~) => {
      guard data_base64.length() <= (MaxOfficeFileBytes + 2) / 3 * 4 else {
        raise Refused(FileTooLarge)
      }
      let bytes = @base64.decode(data_base64) catch {
        _ => raise Refused(InvalidBytes)
      }
      { name, bytes, path: None, }
    }
  }
  guard attachment_name_is_safe(loaded.name) else {
    raise Refused(InvalidFileName)
  }
  guard !loaded.bytes.is_empty() else { raise Refused(EmptyFile) }
  guard loaded.bytes.length() <= MaxOfficeFileBytes else {
    raise Refused(FileTooLarge)
  }
  loaded
}

///|
/// Command-level refusals travel inside the reply so the local bridge cannot
/// flatten them to `op ext:openseek/fs.prepare_attachment failed`.
pub async fn prepare_attachment(
  payload : @protocol.PrepareAttachmentPayload,
  workspaces~ : @workspaces.Registry = Registry(),
) -> @protocol.PrepareAttachmentReply {
  prepare_attachment_inner(payload, workspaces~) catch {
    error => AttachmentRefused(classify_attachment_error(error))
  }
}

///|
async fn prepare_attachment_inner(
  payload : @protocol.PrepareAttachmentPayload,
  workspaces~ : @workspaces.Registry = Registry(),
) -> @protocol.PrepareAttachmentReply {
  if @session_store.conversation_scope(workspaces) is Some(scope) &&
    payload.workspace == scope.workspace.resource_path() &&
    scope.conversation_directory(payload.session) is None {
    let file = load_attachment(payload.source)
    return AttachmentUploadRequired(name=file.name)
  }
  let root = attachment_workspace(
    payload.session,
    payload.workspace,
    workspaces~,
  )
  if payload.source is AttachmentPath(raw_path) {
    let path = resolve_attachment_file(raw_path)
    if path.relative_to(root~) is Some(relative) {
      return WorkspaceAttachment(path=relative.to_string())
    }
  }
  let file = load_attachment(payload.source)
  // Preparing never creates a directory or writes bytes. Only the explicit
  // Upload action invokes import_attachment.
  AttachmentUploadRequired(name=file.name)
}

///|
/// Resolve the nearest existing parent before creating missing directories.
/// Checking only a nonexistent final path would miss an escaping parent link.
async fn ensure_attachment_directory(
  root : @pathx.Absolute,
  directory : @pathx.Relative,
) -> @pathx.Absolute {
  let target = root.join(directory)
  let mut parent = target.to_path()
  while !@fs.exists(parent.to_string()) {
    let next = parent.dirname()
    guard next != parent else { raise Refused(WorkspaceUnavailable) }
    parent = next
  }
  guard root.contains(@pathx.Path(@fs.realpath(parent.to_string())).resolve()) else {
    raise Refused(WorkspacePathEscapes)
  }
  @fs.mkdir(target.to_string(), recursive=true, allow_existing=true)
  guard root.contains(@pathx.Path(@fs.realpath(target.to_string())).resolve()) else {
    raise Refused(WorkspacePathEscapes)
  }
  target
}

///|
/// Command-level refusals travel inside the reply so the local bridge cannot
/// flatten them to `op ext:openseek/fs.import_attachment failed`.
pub async fn import_attachment(
  payload : @protocol.PrepareAttachmentPayload,
  workspaces~ : @workspaces.Registry = Registry(),
) -> @protocol.ImportAttachmentReply {
  import_attachment_inner(payload, workspaces~) catch {
    error => ImportAttachmentRefused(classify_attachment_error(error))
  }
}

///|
async fn import_attachment_inner(
  payload : @protocol.PrepareAttachmentPayload,
  workspaces~ : @workspaces.Registry = Registry(),
) -> @protocol.ImportAttachmentReply {
  if @session_store.conversation_scope(workspaces) is Some(scope) &&
    payload.workspace == scope.workspace.resource_path() {
    ignore(scope.ensure_conversation(payload.session))
  }
  let root = attachment_workspace(
    payload.session,
    payload.workspace,
    workspaces~,
  )
  if payload.source is AttachmentPath(raw_path) {
    let path = resolve_attachment_file(raw_path)
    if path.relative_to(root~) is Some(relative) {
      return ImportedAttachment(path=relative.to_string())
    }
  }
  let file = load_attachment(payload.source)
  let directory = ".openseek/attachments/\{@uuid.mint()}"
  // Check existing parents, including symlinks, before any workspace mutation.
  guard @work_dir.resolve_in_workspace(
      payload.session,
      directory,
      workspace=payload.workspace,
      workspaces~,
    )
    is Some(_) else {
    raise Refused(WorkspacePathEscapes)
  }
  ignore(ensure_attachment_directory(root, directory))
  let relative = "\{directory}/\{file.name}"
  let target = root.join((relative : @pathx.Relative))
  @fs.write_binary(target.to_string(), file.bytes, create_mode=CreateNew)
  ImportedAttachment(path=relative)
}

///|
/// First-send worktree creation changes the execution directory. Carry only
/// the message's imported originals into that checkout, retaining their
/// relative references. Existing originals make retries idempotent.
pub async fn stage_attachments(
  payload : @protocol.StageAttachmentsPayload,
  workspaces~ : @workspaces.Registry = Registry(),
) -> @protocol.EmptyReply {
  let root = attachment_workspace(
    payload.session,
    payload.workspace,
    workspaces~,
  )
  let source_root = if payload.source_root == payload.workspace &&
    @session_store.conversation_scope(workspaces) is Some(scope) &&
    payload.workspace == scope.workspace.resource_path() {
    root
  } else {
    @pathx.Absolute::parse_resource_path(payload.source_root)
  }
  let source_root = @pathx.Path(@fs.realpath(source_root.to_string())).resolve()
  for relative in payload.paths {
    guard relative.split("/").collect()
      is [".openseek", "attachments", id, name] &&
      attachment_name_is_safe(id.to_owned()) &&
      attachment_name_is_safe(name.to_owned()) else {
      raise InvalidRequest("only imported workspace attachments can be staged")
    }
    let target = root.join((relative : @pathx.Relative))
    if @fs.exists(target.to_string()) {
      let existing = load_attachment(AttachmentPath(target.resource_path()))
      guard existing.path is Some(existing_path) && root.contains(existing_path) else {
        raise InvalidRequest("attachment escapes the workspace")
      }
      continue
    }
    let source = source_root.join((relative : @pathx.Relative))
    let file = load_attachment(AttachmentPath(source.resource_path()))
    guard file.path is Some(source_path) && source_root.contains(source_path) else {
      raise InvalidRequest("attachment source escapes the workspace")
    }
    ignore(ensure_attachment_directory(root, ".openseek/attachments/\{id}"))
    @fs.write_binary(target.to_string(), file.bytes, create_mode=CreateNew) catch {
      @os_error.OsError(AlreadyExists, ..) => {
        let existing = load_attachment(AttachmentPath(target.resource_path()))
        guard existing.bytes == file.bytes else {
          raise InvalidRequest(
            "an attachment already exists with different contents",
          )
        }
      }
      error => raise error
    }
  }
  Acknowledged
}
