///|
// Keep only one active paragraph. The base is always the saved page, so a
// deletion, undo or superseded preview cannot accumulate positioning errors.
priv struct PdfLayoutPage {
  original : @protocol.PdfEditableLine
  doc : @pdf.PdfDocument
  line_ids : Array[String]
  paint : PdfPaintContext?
}

///|
fn PdfEditSource::preview_layout(
  self : PdfEditSource,
  edit : @protocol.EditPdfTextPayload,
  page_count : Int32,
) -> PdfLayoutPage? raise @pdfcore.PdfError {
  if edit.segments.is_empty() || edit.line_ids.is_empty() {
    return None
  }
  let matches = (line : @protocol.PdfEditableLine) => {
    line.page == edit.page &&
    line.line_id == edit.line_id &&
    line.line_ids == edit.line_ids &&
    line.expected_line_texts == edit.expected_line_texts &&
    line.editable
  }
  if self.layout is Some(cached) && matches(cached.original) {
    return Some(cached)
  }
  // Another tab may have evicted the source since inspection.
  let lines = match self.lines {
    Some(lines) => lines
    None =>
      match extract_protocol_pdf_lines(self.doc, reuse=(edit.page, [])) {
        Ok(lines) => lines
        Err(_) => return None
      }
  }
  let page_lines = [ for l in lines if l.page == edit.page => l ]
  guard [ for l in page_lines if matches(l) => l ] is [line] else {
    return None
  }
  let doc = if page_count == 1 {
    self.doc
  } else {
    self.doc.pdf_of_pages([edit.page])
  }
  let isolated = if page_lines.length() > 1 {
    pdf_isolate_paragraph(doc, line) catch {
      _ => None
    }
  } else {
    None
  }
  let layout = if isolated is Some(layout) {
    layout
  } else {
    // Page extraction can change opaque line IDs. Ask pdflite for the IDs
    // on the extracted page once, then cache them with the page.
    let line_ids = if edit.page == 1 {
      line.line_ids
    } else {
      let blocks = @textedit.inspect_page_text_blocks(doc, 1) catch {
        _ => return None
      }
      guard blocks.filter(block => pdf_block_matches(block, line))
        is [match_block] &&
        !match_block.line_ids.is_empty() else {
        return None
      }
      match_block.line_ids
    }
    { original: line, doc, line_ids, paint: None, }
  }
  self.layout = Some(layout)
  Some(layout)
}

///|
fn pdf_block_matches(
  block : @textedit.EditableTextBlock,
  line : @protocol.PdfEditableLine,
) -> Bool {
  guard block.status is Editable &&
    block.text == line.text &&
    block.spans.length() == line.spans.length() else {
    return false
  }
  for i, span in block.spans {
    let original = line.spans[i]
    guard span.text == original.text &&
      span.baseline_origin.x == original.baseline_x &&
      span.baseline_origin.y == original.baseline_y &&
      span.font_profile.basefont == original.font_family &&
      span.font_size_user == original.font_size_user else {
      return false
    }
  }
  true
}
