///|
// Keep only one active paragraph. The base is always the saved page, so a
// deletion, undo or superseded preview cannot accumulate positioning errors.
priv struct PdfLayoutPage {
  original : PdfBlock
  doc : @pdf.PdfDocument
  line_ids : Array[String]
  paint : PdfPaintContext?
}

///|
fn PdfEditSource::lookup(
  self : PdfEditSource,
  edit : @protocol.EditPdfTextPayload,
) -> Result[PdfBlock?, String] {
  let matches = (b : PdfBlock) => {
    b.line.page == edit.page && b.line.block_id == edit.block_id
  }
  if self.layout is Some(cached) && matches(cached.original) {
    return Ok(Some(cached.original))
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
fn PdfEditSource::preview_layout(
  self : PdfEditSource,
  original : PdfBlock,
  page_count : Int32,
) -> PdfLayoutPage? raise @pdfcore.PdfError {
  if self.layout is Some(cached) && physical_equal(cached.original, original) {
    return Some(cached)
  }
  let line = original.raw
  let doc = if page_count == 1 {
    self.doc
  } else {
    self.doc.pdf_of_pages([line.page])
  }
  let isolated = if self.lines is Some(lines) &&
    !lines.any(b => b.line.page == line.page && b.line.block_id != line.block_id) {
    None
  } else {
    pdf_isolate_paragraph(doc, original) catch {
      _ => None
    }
  }
  let layout = if isolated is Some(layout) {
    layout
  } else {
    // Page extraction can change opaque line IDs. Ask pdflite for the IDs
    // on the extracted page once, then cache them with the page.
    let line_ids = if page_count == 1 {
      line.line_ids
    } else {
      let blocks = @textedit.inspect_page_text_blocks(doc, 1) catch {
        _ => return None
      }
      guard blocks.filter(block => pdf_block_matches(block, line))
        is [match_block] &&
        match_block.line_ids.length() == line.line_ids.length() else {
        return None
      }
      match_block.line_ids
    }
    { original, doc, line_ids, paint: None, }
  }
  self.layout = Some(layout)
  Some(layout)
}

///|
fn pdf_block_matches(
  block : @textedit.EditableTextBlock,
  line : @textedit.EditableTextBlock,
) -> Bool {
  block.status is Editable &&
  block.text == line.text &&
  block.spans == line.spans
}
