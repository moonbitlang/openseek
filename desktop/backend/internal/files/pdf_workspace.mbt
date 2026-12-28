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
  guard handle.kind() is Regular &&
    handle.size() <= MaxEditorFileBytes.to_int64() else {
    return None
  }
  guard (read_bounded(handle, MaxEditorFileBytes) catch { _ => None })
    is Some(bytes) else {
    return None
  }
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
async fn write_source_checked(
  path : String,
  before : Bytes,
  after : Bytes,
) -> Bool {
  replace_workspace_file(path, after, () => {
    if @fs.read_binary(path) != before {
      raise InvalidRequest("Concurrent source modification")
    }
  }) catch {
    _ => return false
  }
  (@fs.read_binary(path) catch { _ => return false }) == after
}

///|
async fn rollback_sources(writes : ArrayView[@pdfedit.FileWrite]) -> Unit {
  for item in writes {
    ignore(
      write_source_checked(
        item.before.path,
        item.after_bytes,
        item.before.bytes,
      ),
    )
  }
}
