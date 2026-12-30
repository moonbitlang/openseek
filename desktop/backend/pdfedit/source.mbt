///|
/// A saved PDF and the layout snapshot reused while editing its active block.
struct Source {
  doc : @pdf.PdfDocument
  lines : Array[PdfBlock]?
  mut draft : PdfDraft?
  mut layout : (PdfBlock, @textedit.PreparedRichBlock)?
}

///|
priv struct PdfDraft {
  payload : @protocol.EditPdfTextPayload
  fonts : PdfFontConfig
  bytes : Bytes
}

///|
#derive(Eq)
pub(all) struct PdfFontConfig {
  bundled_fonts_dir : String?
  allow_system_fonts : Bool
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
fn pdf_block(layout : @textedit.TextBlockLayout) -> PdfBlock? {
  let block = layout.block
  if block.block_id.is_empty() ||
    !finite_rect_ok(block.bbox) ||
    layout.line_texts.is_empty() {
    return None
  }
  let tb = if finite_rect_ok(block.trimmed_bbox) {
    block.trimmed_bbox
  } else {
    block.bbox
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
      carets: layout.carets[i],
      line_index: sp.line_index,
      text: sp.text,
      min_y: sp.bbox.min_y,
      max_y: sp.bbox.max_y,
    })
  }
  Some({
    raw: block,
    originals: layout.line_texts,
    line: {
      page: block.page,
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

///|
fn pdf_blocks(
  doc : @pdf.PdfDocument,
  reuse? : (Int32, Array[PdfBlock]),
) -> Result[Array[PdfBlock], String] {
  let (first, last) = match reuse {
    Some((changed, _)) => (changed, changed)
    None => {
      let count = doc.pages_of_pagetree_quick() catch {
        err => return Err(@pdfcore.pdf_error_summary(err))
      }
      (1, count)
    }
  }
  let out = []
  for page in first..<=last {
    let layouts = @textedit.inspect_page_text_layout(doc, page) catch {
      err => return Err(pdf_textedit_error_message(err))
    }
    out.append(layouts.filter_map(pdf_block))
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
pub fn Source::open(
  bytes : Bytes,
  inspect~ : Bool = true,
) -> Result[Source, @protocol.InspectPdfTextReply] {
  if bytes.length() > @protocol.MaxOfficeFileBytes {
    return Err(
      PdfTextInspectFailed(message="PDF exceeds maximum preview size."),
    )
  }
  let doc = @pdf.pdf_read_document_from_bytes(bytes) catch {
    err => {
      let summary = @pdfcore.pdf_error_summary(err)
      if summary.has_prefix("Encryption") {
        return Err(PdfTextEncrypted)
      }
      return Err(PdfTextInspectFailed(message=summary))
    }
  }
  if doc.is_encrypted() {
    return Err(PdfTextEncrypted)
  }
  let lines = if inspect {
    match pdf_blocks(doc) {
      Ok(lines) => Some(lines)
      Err(message) => return Err(PdfTextInspectFailed(message~))
    }
  } else {
    None
  }
  Ok({ doc, lines, draft: None, layout: None, })
}

///|
pub fn Source::editable_lines(
  self : Source,
) -> Array[@protocol.PdfEditableLine] {
  self.lines.map_or([], lines => lines.map(b => b.line))
}

///|
async fn[T] with_pdf_fonts(
  config : PdfFontConfig,
  apply : (@textedit.FontResolver) -> T raise @textedit.PdfTextEditError,
) -> Result[T, String] {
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
    try apply(fonts) catch {
      FallbackGlyphMissing(codepoint~, ..) as err => {
        guard missing is Some((profile, cp)) && cp == codepoint else {
          return Err(pdf_textedit_error_message(err))
        }
        match config.find(profile, cp) {
          Ok(Some(font)) => loaded.push((profile, font))
          Ok(None) => return Err(pdf_textedit_error_message(err))
          Err(message) => return Err(message)
        }
        continue
      }
      err => return Err(pdf_textedit_error_message(err))
    } noraise {
      result => return Ok(result)
    }
  }
}

///|
/// Writes are published only after the caller commits the bytes to its store.
pub(all) enum Outcome {
  Reply(@protocol.EditPdfTextReply)
  Write(
    Bytes,
    Source,
    @protocol.PdfTypstSync,
    Array[FileWrite],
    @protocol.PdfTextChange?,
  )
}

///|
pub async fn Source::edit(
  source : Source,
  request : @protocol.PdfWriteRequest,
  config : PdfFontConfig,
  current_sig~ : String,
  preview~ : Bool,
  read~ : async (String, String) -> WorkspaceFile?,
) -> Outcome {
  let doc = source.doc
  let expected_pages = doc.endpage() catch {
    err => return Reply(PdfTextRefused(message=@pdfcore.pdf_error_summary(err)))
  }
  let (out_bytes, original) = match request {
    RestoreSnapshot(data_base64=restore_b64, ..) => {
      if preview {
        return Reply(
          PdfTextRefused(message="History restores cannot be previewed."),
        )
      }
      let bytes = @base64.decode(restore_b64) catch {
        _ =>
          return Reply(
            PdfTextRefused(message="Malformed PDF history snapshot."),
          )
      }
      (bytes, None)
    }
    ReplaceText(payload, ..) => {
      if payload.page < 1 || payload.page > expected_pages {
        return Reply(
          PdfTextRefused(message="Page \{payload.page} is out of range."),
        )
      }
      let original = match source.lookup(payload) {
        Ok(Some(block)) => block
        Ok(None) => return Reply(PdfTextConflict(current_sig=Some(current_sig)))
        Err(message) => return Reply(PdfTextRefused(message~))
      }
      let block = original.raw
      guard original.line.editable &&
        payload.segments.length() == block.spans.length() else {
        return Reply(PdfTextRefused(message="Invalid PDF text replacement."))
      }
      let segments : Array[@textedit.PdfRichSegment] = [
        for i, text in payload.segments => { span_index: Some(i), text, }
      ]
      if preview {
        return Reply(
          source.preview_layout(
            original, payload, segments, config, expected_pages,
          ),
        )
      }
      let bytes = if source.draft is Some(draft) &&
        draft.payload == payload &&
        draft.fonts == config {
        draft.bytes
      } else {
        let edit : @textedit.PdfRichBlockEdit = {
          page: payload.page,
          line_ids: block.line_ids,
          expected_line_texts: original.originals,
          segments,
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
        let edited = match
          with_pdf_fonts(config, fonts => {
            @textedit.apply_rich_block_edits(doc.copy(), [edit], fonts~).0
          }) {
          Ok(edited) => edited
          Err(message) => return Reply(PdfTextRefused(message~))
        }
        @pdf.pdf_write_document(edited) catch {
          err =>
            return Reply(
              PdfTextRefused(message=@pdfcore.pdf_error_summary(err)),
            )
        }
      }
      (bytes, Some(original))
    }
  }
  let updated = match source.verify_write(out_bytes, expected_pages, original) {
    Ok(updated) => updated
    Err(message) => return Reply(PdfTextRefused(message~))
  }
  fn write(
    bytes : Bytes,
    pdf : Source,
    sync : @protocol.PdfTypstSync,
    writes : Array[FileWrite],
  ) -> Outcome {
    let change : @protocol.PdfTextChange? = match (request, original) {
      (RestoreSnapshot(change~, ..), _) => change
      (ReplaceText(payload, ..), Some(block)) =>
        Some({
          page: payload.page,
          block_id: payload.block_id,
          original: block.line.text,
          updated: payload.segments.join(""),
          typst_sources: [],
        })
      _ => None
    }
    let change = match (change, sync) {
      (Some(edit), TypstFallback(source_files~)) =>
        Some({ ..edit, typst_sources: source_files, })
      _ => change
    }
    Write(bytes, pdf, sync, writes, change)
  }
  match (request, original) {
    (RestoreSnapshot(workspace~, typst_restore=Some(restore), ..), _) => {
      guard restore_workspace_typst_patches(workspace, restore, read)
        is Some(writes) else {
        return write(
          out_bytes,
          updated,
          TypstFallback(source_files=restore.patches.map(p => p.source_file)),
          [],
        )
      }
      write(out_bytes, updated, TypstSynced(patches=restore.patches), writes)
    }
    (ReplaceText(payload, workspace~), Some(block)) =>
      match
        prepare_typst_sync_for_replace(
          read, workspace, doc, block, payload, updated,
        ) {
        NoWorkspaceTypst => write(out_bytes, updated, NoTypstSource, [])
        FallbackOnly(source_files) =>
          write(out_bytes, updated, TypstFallback(source_files~), [])
        ReadyToSync(writes~, sourcemap_bytes~, fallback_sources~) => {
          guard replace_embedded_typst_sourcemap(updated.doc, sourcemap_bytes)
            is Some(mapped) &&
            (Some(@pdf.pdf_write_document(mapped)) catch { _ => None })
            is Some(bytes) &&
            source.verify_write(bytes, expected_pages, original) is Ok(synced) else {
            return write(
              out_bytes,
              updated,
              TypstFallback(source_files=fallback_sources),
              [],
            )
          }
          write(
            bytes,
            synced,
            TypstSynced(patches=writes.map(w => w.patch)),
            writes,
          )
        }
      }
    _ => write(out_bytes, updated, NoTypstSource, [])
  }
}

///|
/// Recheck the serialized document after a text edit or source-map update.
fn Source::verify_write(
  source : Source,
  out_bytes : Bytes,
  expected_pages : Int32,
  original : PdfBlock?,
) -> Result[Source, String] {
  if out_bytes.length() > @protocol.MaxOfficeFileBytes {
    return Err("Edited PDF exceeds maximum supported size.")
  }
  let reparsed = @pdf.pdf_read_document_from_bytes(out_bytes) catch {
    err => return Err(@pdfcore.pdf_error_summary(err))
  }
  if reparsed.is_encrypted() {
    return Err("Encrypted PDFs cannot be edited in place.")
  }
  let reparsed_pages = reparsed.endpage() catch {
    err => return Err(@pdfcore.pdf_error_summary(err))
  }
  guard reparsed_pages == expected_pages else {
    return Err("Edited PDF page count verification failed.")
  }
  let reuse = if original is Some(block) {
    source.lines.map(lines => (block.line.page, lines))
  } else {
    None
  }
  let updated_lines = match pdf_blocks(reparsed, reuse?) {
    Ok(lines) => lines
    Err(message) => return Err(message)
  }
  Ok({ doc: reparsed, lines: Some(updated_lines), draft: None, layout: None, })
}
