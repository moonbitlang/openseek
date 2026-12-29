///|
// Keep only the most recently edited document. A draft belongs to this
// exact source and is never used as the base for the next keystroke.
priv struct PdfEditSource {
  target : String
  sig : String
  digest : FixedArray[Byte]
  pdf : @pdfedit.Source
}

///|
priv enum PdfInput {
  Cached(PdfEditSource)
  Disk(Bytes)
}

///|
let pdf_edit_source : Ref[PdfEditSource?] = Ref(None)

///|
fn remember_pdf_source(
  target : String,
  sig : String,
  digest : FixedArray[Byte],
  pdf : @pdfedit.Source,
) -> PdfEditSource {
  record_pdf_digest(target, sig, digest)
  let source : PdfEditSource = { target, sig, digest, pdf, }
  pdf_edit_source.val = Some(source)
  source
}

///|
// Map iteration follows insertion order. Evict old stamps without maintaining
// a separate queue of keys.
let pdf_digests : Map[(String, String), FixedArray[Byte]] = Map([])

///|
fn record_pdf_digest(
  target : String,
  sig : String,
  digest : FixedArray[Byte],
) -> Unit {
  pdf_digests[(target, sig)] = digest
  if pdf_digests.length() > 128 && pdf_digests.keys().next() is Some(oldest) {
    pdf_digests.remove(oldest)
  }
}

///|
/// Inspect all text lines in Page User Space for an open PDF file.
pub async fn inspect_pdf_text(
  payload : @protocol.InspectPdfTextPayload,
) -> @protocol.InspectPdfTextReply {
  let file = @pathx.Absolute::parse_resource_path(payload.path)
  let target = @fs.realpath(file.to_string()) catch { _ => file.to_string() }
  let source = @fs.open(target, mode=ReadOnly) catch {
    err => return PdfTextInspectFailed(message="\{err}")
  }
  defer source.close()
  guard source.kind() is Regular else {
    return PdfTextInspectFailed(message="Target path is not a regular file.")
  }
  let snapshot = read_pdf_snapshot(
    source,
    MaxOfficeFileBytes,
    file_handle_stamp(source),
  ) catch {
    err => return PdfTextInspectFailed(message="\{err}")
  }
  guard snapshot is Some((bytes, sig)) else {
    return PdfTextInspectFailed(message="PDF exceeds maximum preview size.")
  }
  match @pdfedit.Source::open(bytes) {
    Err(reply) => reply
    Ok(parsed) => {
      ignore(remember_pdf_source(target, sig, @crypto.sha256(bytes), parsed))
      PdfTextLines(sig~, lines=parsed.editable_lines())
    }
  }
}

///|
/// Preview uses the same edits and fonts as save, but returns a one-page
/// document before the write path and never advances the on-disk signature.
pub async fn edit_pdf_text(
  request : @protocol.PdfWriteRequest,
  preview~ : Bool = false,
  bundled_fonts_dir? : String,
  allow_system_fonts~ : Bool = true,
) -> @protocol.EditPdfTextReply {
  let (path, expected_sig, workspace) = match request {
    ReplaceText(edit, workspace~) => (edit.path, edit.expected_sig, workspace)
    RestoreSnapshot(path~, expected_sig~, workspace~, ..) =>
      (path, expected_sig, workspace)
  }
  let file = @pathx.Absolute::parse_resource_path(path)
  let target = @fs.realpath(file.to_string()) catch {
    err => return PdfTextRefused(message="\{err}")
  }
  let (data, current_sig) = {
    let source = @fs.open(target, mode=ReadOnly) catch {
      err => return PdfTextRefused(message="\{err}")
    }
    defer source.close()
    guard source.kind() is Regular else {
      return PdfTextRefused(message="Target path is not a regular file.")
    }
    let sig = file_handle_stamp(source)
    // Preview only needs a fresh stamp. Writes always verify the disk bytes.
    if preview &&
      pdf_edit_source.val is Some(cached) &&
      cached.target == target &&
      cached.sig == sig {
      (PdfInput::Cached(cached), sig)
    } else {
      let snapshot = read_pdf_snapshot(source, MaxOfficeFileBytes, sig) catch {
        err => return PdfTextRefused(message="\{err}")
      }
      guard snapshot is Some((bytes, stable)) else {
        return PdfTextRefused(message="PDF exceeds maximum supported size.")
      }
      (Disk(bytes), stable)
    }
  }
  let disk_sha256 = match data {
    Cached(cached) => cached.digest
    Disk(bytes) => @crypto.sha256(bytes)
  }
  let expected = pdf_digests.get((target, expected_sig))
  let content_matches = match expected {
    Some(digest) => digest == disk_sha256
    None => current_sig == expected_sig
  }
  if !content_matches {
    return PdfTextConflict(current_sig=Some(current_sig))
  }
  let source = match data {
    Cached(cached) => cached
    Disk(_) if pdf_edit_source.val is Some(cached) &&
      cached.target == target &&
      cached.digest == disk_sha256 => {
      record_pdf_digest(target, current_sig, disk_sha256)
      let refreshed = { ..cached, sig: current_sig, }
      pdf_edit_source.val = Some(refreshed)
      refreshed
    }
    Disk(bytes) => {
      let parsed = match @pdfedit.Source::open(bytes, inspect=false) {
        Ok(doc) => doc
        Err(PdfTextInspectFailed(message~)) => return PdfTextRefused(message~)
        Err(_) =>
          return PdfTextRefused(
            message="Encrypted PDFs cannot be edited in place.",
          )
      }
      remember_pdf_source(target, current_sig, disk_sha256, parsed)
    }
  }
  let location = if !preview && workspace is Some(root) {
    workspace_pdf(root, file, target) catch {
      err => return PdfTextRefused(message="\{err}")
    }
  } else {
    None
  }
  let (final_out_bytes, final_pdf, final_typst_sync, sources, change) = match
    source.pdf.edit(
      request,
      { bundled_fonts_dir, allow_system_fonts, },
      current_sig~,
      preview~,
      read=(root, path) => {
        if location is Some(_) {
          read_workspace_source(root, path)
        } else {
          None
        }
      },
    ) {
    Reply(reply) => return reply
    Write(bytes, updated, sync, writes, change) =>
      (bytes, updated, sync, writes, change)
  }
  let digest = @crypto.sha256(final_out_bytes)
  let writes = sources.map(w => LocalWrite::{
    path: w.before.path,
    before: Some(w.before.bytes),
    after: w.after_bytes,
  })
  let locks = if location is Some((root, _)) {
    Some(lock_pdf_workspace(root)) catch {
      err => return PdfTextRefused(message="\{err}")
    }
  } else {
    None
  }
  defer (if locks is Some((mutex, lock, _)) {
    lock.release()
    mutex.release()
  })
  async fn check_pdf() -> Unit {
    match file_signature(target) {
      Present(latest) if latest == current_sig => ()
      Present(latest) =>
        if @crypto.sha256(@fs.read_binary(target)) != disk_sha256 {
          raise PdfChanged(Some(latest))
        }
      Missing => raise PdfChanged(None)
      Failed(msg) => raise InvalidRequest(msg)
    }
  }
  try {
    if locks is Some(_) {
      check_pdf()
    }
    if locks is Some((_, _, dir)) &&
      location is Some((_, pdf)) &&
      change is Some(edit) &&
      prepare_pdf_record(
        dir,
        pdf,
        disk_sha256,
        digest,
        edit,
        synced=final_typst_sync is TypstSynced(..),
        restoring=request is RestoreSnapshot(..),
      )
      is Some(record) {
      writes.push(record)
    }
    publish_pdf(target, final_out_bytes, writes, check_pdf)
  } catch {
    @os_error.OsError(AlreadyExists, ..) | WorkspaceChanged =>
      return PdfTextConflict(current_sig=Some(current_sig))
    PdfChanged(latest) => return PdfTextConflict(current_sig=latest)
    @os_error.OsError(NotFound | NotDirectory, ..) =>
      return PdfTextConflict(current_sig=None)
    err => return PdfTextRefused(message="\{err}")
  }
  let new_sig = match saved_pdf_signature(target, final_out_bytes, digest) {
    Ok(sig) => sig
    Err(reply) => return reply
  }
  ignore(remember_pdf_source(target, new_sig, digest, final_pdf))
  PdfTextSaved(
    data_base64=@base64.encode(final_out_bytes),
    sig=new_sig,
    lines=final_pdf.editable_lines(),
    typst_sync=final_typst_sync,
  )
}

///|
#cfg(all(target="native", not(platform="windows")))
#borrow(source, temp)
extern "C" fn pdf_copy_permissions(
  source : @types.Fd,
  temp : @types.Fd,
) -> Int32 = "openseek_pdf_copy_permissions"

///|
#cfg(not(all(target="native", not(platform="windows"))))
fn pdf_copy_permissions(_source : @types.Fd, _temp : @types.Fd) -> Int32 {
  0
}

///|
// The rename succeeded. A cancelled or unavailable stat must not undo the
// companions or lose the result. A digest revision forces a fresh disk read
// on the next edit and uses the same content check as a changed file stamp.
async fn saved_pdf_signature(
  target : String,
  expected : Bytes,
  digest : FixedArray[Byte],
) -> Result[String, @protocol.EditPdfTextReply] {
  let verified = @async.handle_cancellation(() => {
    let saved = @fs.open(target, mode=ReadOnly)
    defer saved.close()
    let size = saved.size()
    let sig = file_stamp(saved.mtime(), saved.ctime(), size)
    // A known replacement is a conflict even if the next stat is cancelled.
    if size != expected.length().to_int64() || saved.read_all() != expected {
      raise PdfChanged(Some(sig))
    }
    match file_signature(target) {
      Present(latest) if latest == sig => sig
      Present(latest) => raise PdfChanged(Some(latest))
      Missing => raise PdfChanged(None)
      Failed(message) => raise InvalidRequest(message)
    }
  }) catch {
    PdfChanged(latest) => return Err(PdfTextConflict(current_sig=latest))
    @os_error.OsError(NotFound | NotDirectory, ..) =>
      return Err(PdfTextConflict(current_sig=None))
    err => {
      if @xlog.warn(category="filesystem") is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "pdf_verification_failed")
        ..write_object_field("path", target)
        ..write_object_field("error", "\{err}")
        .write_object_end()
      }
      None
    }
  }
  match verified {
    Some(sig) => Ok(sig)
    None => Ok("sha256:\{@crypto.bytes_to_hex_string(digest)}")
  }
}
