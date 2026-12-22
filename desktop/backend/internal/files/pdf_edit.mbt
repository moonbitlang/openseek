///|
// Keep only the most recently edited document. A draft belongs to this
// exact source and is never used as the base for the next keystroke.
priv struct PdfEditSource {
  target : String
  sig : String
  digest : FixedArray[Byte]
  doc : @pdf.PdfDocument
  lines : Array[PdfBlock]?
  mut draft : PdfDraft?
  mut layout : PdfLayoutPage?
}

///|
priv enum PdfInput {
  Cached(PdfEditSource)
  Disk(Bytes)
}

///|
priv struct PdfDraft {
  payload : @protocol.EditPdfTextPayload
  fonts : PdfFontConfig
  doc : @pdf.PdfDocument
}

///|
let pdf_edit_source : Ref[PdfEditSource?] = Ref(None)

///|
fn remember_pdf_source(
  target : String,
  sig : String,
  digest : FixedArray[Byte],
  doc : @pdf.PdfDocument,
  lines : Array[PdfBlock]?,
) -> PdfEditSource {
  record_pdf_digest(target, sig, digest)
  let source : PdfEditSource = {
    target,
    sig,
    digest,
    doc,
    lines,
    draft: None,
    layout: None,
  }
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
fn pdf_hex_codepoint(cp : Int32) -> String {
  cp.to_string(radix=16).to_upper().pad_start(4, '0')
}

///|
fn pdf_editability_reason(status : @textedit.EditabilityStatus) -> String {
  match status {
    Editable => "editable"
    ReadOnlyType3Font => "Type 3 bitmap/procedural font"
    ReadOnlyVerticalOrDegenerateMatrix => "vertical or non-standard text matrix"
    ReadOnlyUnmappedEncoding => "font lacks a Unicode character mapping"
  }
}

///|
fn pdf_textedit_error_message(err : @textedit.PdfTextEditError) -> String {
  match err {
    Pdf(e) => @pdfcore.pdf_error_summary(e)
    PageOutOfRange(p) => "Page \{p} is out of range."
    InvalidCharRange(start~, end~, length~) =>
      "Character range \{start}..\{end} is out of bounds (length \{length})."
    OverlappingEditsOnLine(page~, line_id~) =>
      "Overlapping edits on page \{page} (\{line_id})."
    TargetNotFound(page~, expected~) =>
      "Target text '\{expected}' was not found on page \{page}."
    AmbiguousTarget(page~, candidates~) =>
      "Ambiguous text target on page \{page} (\{candidates} matches)."
    TextMismatch(expected~, actual~) =>
      "Text changed before saving (expected '\{expected}', found '\{actual}')."
    NotEditable(status) =>
      "This text line cannot be edited in place (\{pdf_editability_reason(status)})."
    FallbackGlyphMissing(codepoint~, basefont~) =>
      "Missing glyph U+\{pdf_hex_codepoint(codepoint)} for font '\{basefont}'."
  }
}

///|
fn finite_rect_ok(b : @pdfgeom.PdfRectangle) -> Bool {
  b.min_x.is_finite() &&
  b.min_y.is_finite() &&
  b.max_x.is_finite() &&
  b.max_y.is_finite() &&
  b.min_x <= b.max_x &&
  b.min_y <= b.max_y
}

///|
priv struct PdfBlock {
  raw : @textedit.EditableTextBlock
  originals : Array[String]
  line : @protocol.PdfEditableLine
}

///|
/// The text editor groups glyphs into spans. Recover the original insertion
/// points from the page operators before sending those spans to the viewer.
priv struct PdfGlyph {
  text : String
  x : Double
  right : Double
  y : Double
}

///|
fn pdf_span_carets(
  span : @textedit.EditableTextSpan,
  glyphs : Array[PdfGlyph],
) -> Array[(Int32, Double)] {
  let box = span.bbox
  let stops : Array[(Int32, Double)] = [(0, box.min_x)]
  let mut low = 0
  let mut high = glyphs.length()
  while low < high {
    let mid = (low + high) / 2
    if glyphs[mid].x < box.min_x - 0.01 {
      low = mid + 1
    } else {
      high = mid
    }
  }
  let mut offset = 0
  let mut right = box.min_x
  for i in low..<glyphs.length() {
    let g = glyphs[i]
    if g.x >= box.max_x || offset >= span.text.length() {
      break
    }
    if g.y < box.min_y || g.y > box.max_y {
      continue
    }
    // A TJ adjustment may be represented as a space with no glyph.
    let mut start = offset
    if span.text[start:].has_prefix(" ") && g.text != " " {
      start += 1
    }
    if span.text[start:].has_prefix(g.text) {
      if start > offset && offset > 0 {
        stops.push((offset, right.min(g.x)))
      }
      if start > 0 {
        stops.push((start, g.x))
      }
      right = g.right
      offset = start + g.text.length()
    }
  }
  // pdflite attaches the space between wrapped words to the previous
  // span. Its last glyph ends before that space, the next row starts after it.
  let end = if span.text[offset:] == " " { offset } else { span.text.length() }
  stops.push((end, box.max_x))
  stops
}

///|
fn pdf_blocks(
  doc : @pdf.PdfDocument,
  reuse? : (Int32, Array[PdfBlock]),
) -> Result[Array[PdfBlock], String] {
  let out : Array[PdfBlock] = []
  let pages = doc.pages_of_pagetree() catch {
    err => return Err(@pdfcore.pdf_error_summary(err))
  }
  for index, pdf_page in pages {
    let page = index + 1
    // pdflite rewrites the edited page with new streams and resources.
    // Retain the page order and skip indexing every untouched page.
    if reuse is Some((changed, _)) && page != changed {
      continue
    }
    let page_lines = @textedit.inspect_page_text_lines(doc, page) catch {
      err => return Err(pdf_textedit_error_message(err))
    }
    let line_by_id = Map::from_iter(
      page_lines.iter().map(l => (l.line_id, l.text)),
    )
    let page_blocks = @textedit.inspect_page_text_blocks(doc, page) catch {
      err => return Err(pdf_textedit_error_message(err))
    }
    if page_blocks.is_empty() {
      continue
    }
    let entries = doc.content_entries_of_page(pdf_page) catch {
      err => return Err(@pdfcore.pdf_error_summary(err))
    }
    let glyphs : Array[PdfGlyph] = []
    for entry in entries {
      if entry.object is PdfContentGlyphObject(_, _, text) && !text.is_empty() {
        let b = entry.bounding_box
        glyphs.push({ text, x: b.x0, right: b.x3, y: (b.y0 + b.y1) / 2, })
      }
    }
    glyphs.sort_by((a, b) => a.x.compare(b.x))
    for block in page_blocks {
      let b = block.bbox
      if block.block_id.is_empty() || !finite_rect_ok(b) {
        continue
      }
      let tb = if finite_rect_ok(block.trimmed_bbox) {
        block.trimmed_bbox
      } else {
        b
      }
      let originals = []
      for id in block.line_ids {
        guard line_by_id.get(id) is Some(text) else {
          return Err("Missing PDF source line")
        }
        originals.push(text)
      }
      if originals.is_empty() {
        continue
      }
      let spans : Array[@protocol.PdfEditableSpan] = []
      for i, sp in block.spans {
        // The editor preserves empty runs and sends replacements in this order.
        if sp.span_index != i ||
          sp.font_size_user <= 0 ||
          !sp.font_size_user.is_finite() ||
          !finite_rect_ok(sp.bbox) {
          spans.clear()
          break
        }
        spans.push({
          carets: pdf_span_carets(sp, glyphs),
          line_index: sp.line_index,
          text: sp.text,
          min_y: sp.bbox.min_y,
          max_y: sp.bbox.max_y,
        })
      }
      out.push({
        raw: block,
        originals,
        line: {
          page,
          block_id: block.block_id,
          bounds: (tb.min_x, tb.min_y, tb.max_x, tb.max_y),
          text: block.text,
          spans,
          editable: block.status is Editable &&
          block.baseline_angle_rad.abs() <= 0.01 &&
          !spans.is_empty(),
        },
      })
    }
  }
  if reuse is Some((changed, original)) {
    let lines = [ for l in original if l.line.page < changed => l ]
    lines.append(out)
    for l in original {
      if l.line.page > changed {
        lines.push(l)
      }
    }
    return Ok(lines)
  }
  Ok(out)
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
  let doc = @pdf.pdf_read_document_from_bytes(bytes) catch {
    err => {
      let summary = @pdfcore.pdf_error_summary(err)
      if summary.has_prefix("Encryption") {
        return PdfTextEncrypted
      }
      return PdfTextInspectFailed(message=summary)
    }
  }
  if doc.is_encrypted() {
    return PdfTextEncrypted
  }
  match pdf_blocks(doc) {
    Ok(lines) => {
      ignore(
        remember_pdf_source(
          target,
          sig,
          @crypto.sha256(bytes),
          doc,
          Some(lines),
        ),
      )
      PdfTextLines(sig~, lines=lines.map(b => b.line))
    }
    Err(message) => PdfTextInspectFailed(message~)
  }
}

///|
async fn apply_pdf_edit(
  doc : @pdf.PdfDocument,
  edit : @textedit.PdfRichBlockEdit,
  config : PdfFontConfig,
) -> Result[@pdf.PdfDocument, String] {
  // pdflite resolves synchronously. Retry only when an asynchronous font
  // lookup supplied a new face for the missing style and glyph.
  let loaded : Array[
    (@textedit.PdfFontStyleProfile, @textedit.FallbackFontData),
  ] = []
  let mut missing = None
  let fonts = @textedit.FontResolver::custom((profile, cp) => {
    for (style, font) in loaded {
      if profile == style &&
        @pdf.pdf_sfnt_has_glyph(font.bytes, cp, face_index=font.face_index) {
        return Some(font)
      }
    }
    missing = Some((profile, cp))
    None
  })
  for ;; {
    missing = None
    try @textedit.apply_rich_block_edits(doc.copy(), [edit], fonts~) catch {
      FallbackGlyphMissing(codepoint~, ..) as err => {
        guard missing is Some((profile, cp)) &&
          cp == codepoint &&
          config.find(profile, cp) is Some(font) else {
          return Err(pdf_textedit_error_message(err))
        }
        loaded.push((profile, font))
        continue
      }
      err => return Err(pdf_textedit_error_message(err))
    } noraise {
      (edited, _) => return Ok(edited)
    }
  }
}

///|
// Resolve the original target once. Subsequent revisions use the same
// paragraph template, independently of the last draft's line breaks.
async fn preview_pdf_layout(
  source : PdfEditSource,
  payload : @protocol.EditPdfTextPayload,
  original : PdfBlock,
  edit : @textedit.PdfRichBlockEdit,
  expected_pages : Int32,
  config : PdfFontConfig,
) -> @protocol.EditPdfTextReply? {
  guard (source.preview_layout(original, expected_pages) catch { _ => None })
    is Some(layout) else {
    return None
  }
  let page_edit = { ..edit, page: 1, line_ids: layout.line_ids, }
  guard apply_pdf_edit(layout.doc, page_edit, config) is Ok(edited) else {
    return None
  }
  guard pdf_blocks(edited) is Ok(lines) else { return None }
  guard (layout.restore_paint(edited) catch { _ => false }) else { return None }
  let bytes = @pdf.pdf_write_document(edited) catch { _ => return None }
  if bytes.length() > MaxOfficeFileBytes {
    return Some(
      PdfTextRefused(message="Edited PDF exceeds maximum supported size."),
    )
  }
  if expected_pages == 1 && layout.paint is None {
    source.draft = Some({ payload, fonts: config, doc: edited, })
  }
  Some(pdf_preview(bytes, original, lines, payload.segments.join("")))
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
    ReplaceText(edit) => (edit.path, edit.expected_sig)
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
      let doc = @pdf.pdf_read_document_from_bytes(bytes) catch {
        err => return PdfTextRefused(message=@pdfcore.pdf_error_summary(err))
      }
      if doc.is_encrypted() {
        return PdfTextRefused(
          message="Encrypted PDFs cannot be edited in place.",
        )
      }
      remember_pdf_source(target, current_sig, disk_sha256, doc, None)
    }
  }
  let doc = source.doc
  let expected_pages = doc.endpage() catch {
    err => return PdfTextRefused(message=@pdfcore.pdf_error_summary(err))
  }
  let (out_bytes, preview_target) = match request {
    RestoreSnapshot(data_base64=restore_b64, ..) => {
      if preview {
        return PdfTextRefused(message="History restores cannot be previewed.")
      }
      let restored = @base64.decode(restore_b64) catch {
        _ => return PdfTextRefused(message="Malformed PDF history snapshot.")
      }
      (restored, None)
    }
    ReplaceText(payload) => {
      if payload.page < 1 || payload.page > expected_pages {
        return PdfTextRefused(message="Page \{payload.page} is out of range.")
      }
      let config : PdfFontConfig = { bundled_fonts_dir, allow_system_fonts, }
      let original = match source.lookup(payload) {
        Ok(Some(block)) => block
        Ok(None) => return PdfTextConflict(current_sig=Some(current_sig))
        Err(message) => return PdfTextRefused(message~)
      }
      let block = original.raw
      guard original.line.editable &&
        payload.segments.length() == block.spans.length() else {
        return PdfTextRefused(message="Invalid PDF text replacement.")
      }
      let edit : @textedit.PdfRichBlockEdit = {
        page: payload.page,
        line_ids: block.line_ids,
        expected_line_texts: original.originals,
        segments: [
          for i, text in payload.segments => { span_index: Some(i), text, }
        ],
        wrap_width_user: if block.is_multiline_paragraph {
          Some(block.wrap_width_user)
        } else {
          None
        },
        line_leading_user: if block.is_multiline_paragraph {
          Some(block.line_leading_user)
        } else {
          None
        },
      }
      if preview &&
        preview_pdf_layout(
          source, payload, original, edit, expected_pages, config,
        )
        is Some(reply) {
        return reply
      }
      let updated_doc = if source.draft is Some(draft) &&
        draft.payload == payload &&
        draft.fonts == config {
        draft.doc
      } else {
        let edited = match apply_pdf_edit(doc, edit, config) {
          Ok(edited) => edited
          Err(message) => return PdfTextRefused(message~)
        }
        if preview {
          source.draft = Some({ payload, fonts: config, doc: edited, })
        }
        edited
      }
      let output = if preview && expected_pages > 1 {
        updated_doc.pdf_of_pages([payload.page]) catch {
          err => return PdfTextRefused(message=@pdfcore.pdf_error_summary(err))
        }
      } else {
        updated_doc
      }
      let written = @pdf.pdf_write_document(output) catch {
        err => return PdfTextRefused(message=@pdfcore.pdf_error_summary(err))
      }
      (written, if preview { Some((original, payload)) } else { None })
    }
  }
  if out_bytes.length() > MaxOfficeFileBytes {
    return PdfTextRefused(message="Edited PDF exceeds maximum supported size.")
  }
  let reparsed = @pdf.pdf_read_document_from_bytes(out_bytes) catch {
    err => return PdfTextRefused(message=@pdfcore.pdf_error_summary(err))
  }
  if reparsed.is_encrypted() {
    return PdfTextRefused(message="Encrypted PDFs cannot be edited in place.")
  }
  let reparsed_pages = reparsed.endpage() catch {
    err => return PdfTextRefused(message=@pdfcore.pdf_error_summary(err))
  }
  guard reparsed_pages == (if preview { 1 } else { expected_pages }) else {
    return PdfTextRefused(message="Edited PDF page count verification failed.")
  }
  let reuse = if !preview && request is ReplaceText(payload) {
    source.lines.map(lines => (payload.page, lines))
  } else {
    None
  }
  let updated_lines = match pdf_blocks(reparsed, reuse?) {
    Ok(lines) => lines
    Err(message) => return PdfTextRefused(message~)
  }
  if preview_target is Some((original, payload)) {
    return pdf_preview(
      out_bytes,
      original,
      updated_lines,
      payload.segments.join(""),
    )
  }
  let mut conflict : @protocol.EditPdfTextReply? = None
  @atomic_file.write_atomic(
    target,
    temp_file => {
      temp_file.write(out_bytes)
      if !(@async.platform is Windows) {
        let source = @fs.open(target, mode=ReadOnly)
        defer source.close()
        if pdf_copy_permissions(source.fd(), temp_file.fd()) != 0 {
          raise InvalidRequest("Cannot preserve PDF file permissions.")
        }
      }
    },
    permission=0o600,
    replace=true,
    before_commit=() => {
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
    },
  ) catch {
    InvalidRequest(_) if conflict is Some(reply) => return reply
    @os_error.OsError(NotFound | NotDirectory, ..) =>
      return PdfTextConflict(current_sig=None)
    err => return PdfTextRefused(message="\{err}")
  }
  let new_sig = match verified_pdf_signature(target, out_bytes) {
    Ok(sig) => sig
    Err(reply) => return reply
  }
  ignore(
    remember_pdf_source(
      target,
      new_sig,
      @crypto.sha256(out_bytes),
      reparsed,
      Some(updated_lines),
    ),
  )
  PdfTextSaved(
    data_base64=@base64.encode(out_bytes),
    sig=new_sig,
    lines=updated_lines.map(b => b.line),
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
