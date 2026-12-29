///|
// Resolve symlinks before checking workspace containment, including on undo.
async fn read_workspace_source(
  root : String,
  path : String,
) -> @pdfedit.WorkspaceFile? {
  let workspace = @fs.realpath(
    @pathx.Absolute::parse_resource_path(root).to_string(),
  ) catch {
    _ => return None
  }
  let real = @fs.realpath(
    @pathx.Absolute::parse_resource_path(path).to_string(),
  ) catch {
    _ => return None
  }
  guard @pathx.Path(workspace).to_absolute() is Some(ws) &&
    @pathx.Path(real).to_absolute() is Some(file) &&
    ws.contains(file) &&
    real.has_suffix(".typ") else {
    return None
  }
  let handle = @fs.open(real, mode=ReadOnly) catch { _ => return None }
  defer handle.close()
  guard handle.kind() is Regular else { return None }
  let bytes = handle.read_all() catch { _ => return None }
  Some({ path: real, sig: file_handle_stamp(handle), bytes, })
}

///|
async fn replace_workspace_file(
  path : String,
  bytes : Bytes,
  check : async () -> Unit,
) -> Unit {
  @atomic_file.write_atomic(
    path,
    temp => {
      temp.write(bytes)
      if !(@async.platform is Windows) {
        let source = @fs.open(path, mode=ReadOnly)
        defer source.close()
        if pdf_copy_permissions(source.fd(), temp.fd()) != 0 {
          raise InvalidRequest("Cannot preserve file permissions.")
        }
      }
    },
    permission=0o600,
    replace=true,
    before_commit=check,
  )
}

///|
priv suberror PdfSaveError {
  PdfChanged(String?)
  WorkspaceChanged
}

///|
async fn replace_if_unchanged(
  path : String,
  before : Bytes,
  after : Bytes,
) -> Unit {
  replace_workspace_file(path, after, () => {
    if @fs.read_binary(path) != before {
      raise WorkspaceChanged
    }
  }) catch {
    @os_error.OsError(NotFound | NotDirectory, ..) => raise WorkspaceChanged
    err => raise err
  }
}

///|
async fn rollback_writes(writes : ArrayView[LocalWrite]) -> Unit nocancel {
  let failed = []
  @async.protect_from_cancel(() => {
    for i in (writes.length() - 1)>=..0 {
      let { path, before, after, } = writes[i]
      try {
        match before {
          Some(original) => {
            replace_if_unchanged(path, after, original)
            if @fs.read_binary(path) != original {
              raise WorkspaceChanged
            }
          }
          None => {
            if @fs.read_binary(path) != after {
              raise WorkspaceChanged
            }
            @fs.remove(path)
          }
        }
      } catch {
        _ => failed.push(path)
      }
    }
  })
  if !failed.is_empty() {
    if @xlog.warn(category="filesystem") is Some(event) {
      event
      ..write_object_begin()
      ..write_object_field("event", "pdf_rollback_failed")
      ..write_object_field("paths", failed)
      .write_object_end()
    }
    raise InvalidRequest(
      "PDF save failed. Could not restore workspace files: \{failed.join(", ")}",
    )
  }
}

///|
// Stage the PDF first. The final rename commits the whole save. Until then,
// every published companion file belongs to this scope, including on cancellation.
async fn publish_pdf(
  target : String,
  bytes : Bytes,
  writes : ArrayView[LocalWrite],
  check_pdf : async () -> Unit,
) -> Unit {
  let mut committed = 0
  errdefer (if committed > 0 { rollback_writes(writes[:committed]) })
  replace_workspace_file(target, bytes, () => {
    for { path, before, after, } in writes {
      match before {
        Some(old) => replace_if_unchanged(path, old, after)
        None =>
          @atomic_file.write_atomic(
            path,
            temp => temp.write(after),
            permission=0o600,
            replace=false,
          )
      }
      committed += 1
      if @fs.read_binary(path) != after {
        raise WorkspaceChanged
      }
    }
    check_pdf()
  })
}

///|
priv struct LocalWrite {
  path : String
  before : Bytes?
  after : Bytes
}

///|
async fn workspace_pdf(
  root : String,
  file : @pathx.Absolute,
  target : String,
) -> (String, String)? {
  let workspace = @pathx.Absolute::parse_resource_path(root)
  guard workspace.contains(file) else { return None }
  let real = @fs.realpath(workspace.to_string())
  guard @pathx.Path(real).to_absolute() is Some(ws) &&
    @pathx.Path(target).to_absolute() is Some(actual) &&
    actual.relative_to(root=ws) is Some(relative) else {
    return None
  }
  Some((real, relative.to_string()))
}

///|
let pdf_save_mutexes : Map[String, @async.Mutex] = Map([])

///|
// Different PDFs may share a Typst source. Order commits per real workspace
// across tasks in this host and across separate host processes.
async fn lock_pdf_workspace(
  root : String,
) -> (@async.Mutex, @fsx.FileLock, String) {
  let mutex = pdf_save_mutexes.get_or_init(root, () => Mutex())
  mutex.acquire()
  errdefer mutex.release()
  guard @pdf_edits.directory(root, create=true) is Some(dir) else {
    fail("Missing PDF edit directory")
  }
  let lock = @fsx.FileLock::acquire(Path("\{dir}/workspace"))
  (mutex, lock, dir)
}

///|
async fn prepare_pdf_record(
  dir : String,
  pdf : String,
  before : FixedArray[Byte],
  after : FixedArray[Byte],
  change : @protocol.PdfTextChange,
  synced~ : Bool,
  restoring~ : Bool,
) -> LocalWrite? {
  let path = "\{dir}/\{@pdf_edits.filename(pdf)}"
  let previous = try {
    guard @fs.kind(path, follow_symlink=false) is Regular else {
      raise InvalidRequest("Invalid PDF edit record.")
    }
    Some(@fs.read_binary(path))
  } catch {
    @os_error.OsError(NotFound, ..) => None
    err => raise err
  }
  let bytes = @pdfedit.update_record(
    pdf,
    previous,
    before=@crypto.bytes_to_hex_string(before),
    after=@crypto.bytes_to_hex_string(after),
    change~,
    synced~,
    restoring~,
  )
  bytes.map(after => { path, before: previous, after, })
}
