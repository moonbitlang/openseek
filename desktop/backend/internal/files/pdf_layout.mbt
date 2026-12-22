///|
fn PdfEditSource::lookup(
  self : PdfEditSource,
  edit : @protocol.EditPdfTextPayload,
) -> Result[PdfBlock?, String] {
  let matches = (b : PdfBlock) => {
    b.line.page == edit.page && b.line.block_id == edit.block_id
  }
  if self.layout is Some((original, _)) && matches(original) {
    return Ok(Some(original))
  }
  // Another tab may have evicted the source since inspection.
  let blocks = match self.lines {
    Some(lines) => lines
    None =>
      match pdf_blocks(self.doc, reuse=(edit.page, [])) {
        Ok(blocks) => blocks
        Err(message) => return Err(message)
      }
  }
  Ok(if blocks.filter(matches) is [block] { Some(block) } else { None })
}

///|
// Every draft starts from the same saved block, even after a reflow or deletion.
async fn PdfEditSource::preview_layout(
  self : PdfEditSource,
  original : PdfBlock,
  payload : @protocol.EditPdfTextPayload,
  segments : Array[@textedit.PdfRichSegment],
  config : PdfFontConfig,
  page_count : Int32,
) -> @protocol.EditPdfTextReply {
  let prepared = match self.layout {
    Some((block, prepared)) if physical_equal(block, original) => prepared
    _ => {
      let prepared = @textedit.prepare_rich_block(self.doc, original.raw) catch {
        err => return PdfTextRefused(message=pdf_textedit_error_message(err))
      }
      self.layout = Some((original, prepared))
      prepared
    }
  }
  let (page, layouts) = match
    with_pdf_fonts(config, fonts => prepared.preview(segments, fonts~)) {
    Ok(result) => result
    Err(message) => return PdfTextRefused(message~)
  }
  let bytes = @pdf.pdf_write_document(page) catch {
    err => return PdfTextRefused(message=@pdfcore.pdf_error_summary(err))
  }
  if bytes.length() > MaxOfficeFileBytes {
    return PdfTextRefused(message="Edited PDF exceeds maximum supported size.")
  }
  // Only a single-page source can be saved directly from preview bytes.
  if page_count == 1 {
    self.draft = Some({ payload, fonts: config, bytes, })
  }
  pdf_preview(
    bytes,
    original,
    layouts.filter_map(pdf_block),
    payload.segments.join(""),
  )
}
