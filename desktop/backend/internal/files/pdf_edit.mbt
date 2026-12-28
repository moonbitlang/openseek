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
  let (path, expected_sig) = match request {
    ReplaceText(edit, ..) => (edit.path, edit.expected_sig)
    RestoreSnapshot(path~, expected_sig~, ..) => (path, expected_sig)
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
  let (final_out_bytes, final_pdf, final_typst_sync, writes) = match
    source.pdf.edit(
      request,
      { bundled_fonts_dir, allow_system_fonts, },
      current_sig~,
      preview~,
      read=read_workspace_source,
    ) {
    Reply(reply) => return reply
    Write(bytes, updated, sync, writes) => (bytes, updated, sync, writes)
  }
  for i, item in writes {
    if !write_source_checked(
        item.before.path,
        item.before.bytes,
        item.after_bytes,
      ) {
      rollback_sources(writes[:i])
      return PdfTextConflict(current_sig=Some(current_sig))
    }
  }
  let mut conflict : @protocol.EditPdfTextReply? = None
  replace_workspace_file(target, final_out_bytes, () => {
    match file_signature(target) {
      Present(latest) if latest == current_sig => ()
      Present(latest) => {
        let latest_bytes = @fs.read_binary(target) catch {
          err => raise InvalidRequest("\{err}")
        }
        if @crypto.sha256(latest_bytes) != disk_sha256 {
          conflict = Some(PdfTextConflict(current_sig=Some(latest)))
          raise InvalidRequest("concurrent modification")
        }
      }
      Missing => {
        conflict = Some(PdfTextConflict(current_sig=None))
        raise InvalidRequest("target file was deleted before save")
      }
      Failed(msg) => raise InvalidRequest(msg)
    }
  }) catch {
    InvalidRequest(_) if conflict is Some(reply) => {
      rollback_sources(writes)
      return reply
    }
    @os_error.OsError(NotFound | NotDirectory, ..) => {
      rollback_sources(writes)
      return PdfTextConflict(current_sig=None)
    }
    err => {
      rollback_sources(writes)
      return PdfTextRefused(message="\{err}")
    }
  }
  let new_sig = match verified_pdf_signature(target, final_out_bytes) {
    Ok(sig) => sig
    Err(reply) => {
      rollback_sources(writes)
      return reply
    }
  }
  ignore(
    remember_pdf_source(
      target,
      new_sig,
      @crypto.sha256(final_out_bytes),
      final_pdf,
    ),
  )
  PdfTextSaved(
    data_base64=@base64.encode(final_out_bytes),
    sig=new_sig,
    lines=final_pdf.editable_lines(),
    typst_sync=final_typst_sync,
  )
}

///|
#cfg(not(platform="windows"))
#borrow(source, temp)
extern "C" fn pdf_copy_permissions(
  source : @types.Fd,
  temp : @types.Fd,
) -> Int32 = "openseek_pdf_copy_permissions"

///|
#cfg(platform="windows")
fn pdf_copy_permissions(_source : @types.Fd, _temp : @types.Fd) -> Int32 {
  0
}

///|
// Another writer may have replaced the file between rename and open. Never
// associate that writer's signature with our bytes or cached layout.
async fn verified_pdf_signature(
  target : String,
  expected : Bytes,
) -> Result[String, @protocol.EditPdfTextReply] {
  let saved = @fs.open(target, mode=ReadOnly) catch {
    @os_error.OsError(NotFound | NotDirectory, ..) =>
      return Err(PdfTextConflict(current_sig=None))
    err => return Err(PdfTextRefused(message="\{err}"))
  }
  defer saved.close()
  let size = saved.size()
  let sig = file_stamp(saved.mtime(), saved.ctime(), size)
  let matches = size == expected.length().to_int64() &&
    saved.read_all() == expected
  match file_signature(target) {
    Present(latest) if matches && latest == sig => Ok(sig)
    Present(latest) => Err(PdfTextConflict(current_sig=Some(latest)))
    Missing => Err(PdfTextConflict(current_sig=None))
    Failed(message) => Err(PdfTextRefused(message~))
  }
}
