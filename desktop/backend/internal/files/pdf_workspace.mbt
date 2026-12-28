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
  TypstChanged
}

///|
async fn replace_source(path : String, before : Bytes, after : Bytes) -> Unit {
  replace_workspace_file(path, after, () => {
    if @fs.read_binary(path) != before {
      raise TypstChanged
    }
  }) catch {
    @os_error.OsError(NotFound | NotDirectory, ..) => raise TypstChanged
    err => raise err
  }
}

///|
async fn rollback_sources(
  writes : ArrayView[@pdfedit.FileWrite],
  failure : @protocol.EditPdfTextReply,
) -> @protocol.EditPdfTextReply {
  let failed = []
  @async.protect_from_cancel(() => {
    for i in (writes.length() - 1)>=..0 {
      let { before, after_bytes, } = writes[i]
      try {
        replace_source(before.path, after_bytes, before.bytes)
        if @fs.read_binary(before.path) != before.bytes {
          raise TypstChanged
        }
      } catch {
        _ => failed.push(before.path)
      }
    }
  })
  if failed.is_empty() {
    failure
  } else {
    PdfTextRefused(
      message="PDF save failed. Could not restore Typst sources: \{failed.join(", ")}",
    )
  }
}
