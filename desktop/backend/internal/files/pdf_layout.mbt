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
priv struct PdfPaintContext {
  prefix : ArrayView[@pdfcontent.PdfContentOp]
  suffix : ArrayView[@pdfcontent.PdfContentOp]
  start : Int32
}

///|
// pdflite 0.4.12 encodes the first and last show operators in root-stream
// line IDs. Other formats (including Form XObjects) use normal page editing.
fn pdf_show_range(id : String) -> (Int32, Int32)? {
  guard [ for part in id.split(":") => part ] is [_, "s0", ops, _] &&
    ops.has_prefix("o") &&
    [ for n in ops[1:].split("-") => n ] is [a, b] else {
    return None
  }
  Some((@string.parse_int(a), @string.parse_int(b))) catch {
    _ => None
  }
}

///|
// Only skip independent text flows. A Tj/TJ advances the current text
// matrix, so never remove a neighbor sharing the paragraph's pen position.
fn pdf_isolate_paragraph(
  doc : @pdf.PdfDocument,
  line : @protocol.PdfEditableLine,
) -> PdfLayoutPage? raise @pdfcore.PdfError {
  guard doc.pages_of_pagetree() is [page] else { return None }
  let ops = doc.parse_content_ops_with_resources(page.resources, page.content)
  let mut lo = ops.length()
  let mut hi = -1
  for id in line.line_ids {
    guard pdf_show_range(id) is Some((a, b)) else { return None }
    lo = lo.min(a)
    hi = hi.max(b)
  }
  guard lo >= 0 && hi >= lo && hi < ops.length() else { return None }
  let before = []
  let mut last_show : Bool? = None
  for i, op in ops {
    match op {
      Op_BT | Op_ET | Op_Tm(_) | Op_Td(_, _) | Op_TD(_, _) | Op_Tstar =>
        last_show = None
      Op_Tj(_) | Op_TJ(_) => {
        let inside = i >= lo && i <= hi
        if last_show is Some(previous) && previous != inside {
          return None
        }
        last_show = Some(inside)
      }
      Op_quote(_) | Op_double_quote(_, _, _) => return None
      _ => ()
    }
  }
  // Only the saved graphics and text state leading into the target can
  // affect layout. Do not replay preceding text/images or any later rows.
  for op in ops[:lo] {
    match op {
      Op_Tj(_) | Op_TJ(_) | Op_Do(_) | Op_InlineImage(_, _, _) => ()
      _ => before.push(op)
    }
  }
  let paint : PdfPaintContext = {
    prefix: ops[:lo],
    suffix: ops[hi + 1:],
    start: before.length(),
  }
  before.append(ops[lo:hi + 1])
  before.push(Op_ET)
  let stream = @pdf.pdf_content_stream_of_ops(before)
  let isolated = doc.change_pages([{ ..page, content: [stream], }])
  let blocks = @textedit.inspect_page_text_blocks(isolated, 1) catch {
    _ => return None
  }
  guard blocks is [block] &&
    block.line_ids is [first, ..] &&
    pdf_show_range(first) is Some((start, _)) &&
    start == paint.start &&
    block.status is Editable &&
    block.text == line.text &&
    block.spans.length() == line.spans.length() else {
    return None
  }
  for i, span in block.spans {
    let original = line.spans[i]
    guard span.text == original.text &&
      span.baseline_origin.x == original.baseline_x &&
      span.baseline_origin.y == original.baseline_y &&
      span.font_profile.basefont == original.font_family &&
      span.font_size_user == original.font_size_user else {
      return None
    }
  }
  Some({
    original: line,
    doc: isolated,
    line_ids: block.line_ids,
    paint: Some(paint),
  })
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
    // Page extraction renumbers the page but preserves its content stream.
    let line_ids = [
      for id in line.line_ids => {
        guard id.strip_prefix("p\{edit.page}:") is Some(rest) else {
          return None
        }
        "p1:\{rest}"
      }
    ]
    { original: line, doc, line_ids, paint: None, }
  }
  self.layout = Some(layout)
  Some(layout)
}

///|
// Reinsert the untouched operators in their original paint order. Only the
// active block has gone through font resolution, reflow and caret extraction.
fn PdfLayoutPage::restore_paint(
  self : PdfLayoutPage,
  edited : @pdf.PdfDocument,
) -> Bool raise @pdfcore.PdfError {
  guard self.paint is Some(paint) else { return true }
  let page = edited.pages_of_pagetree()[0]
  guard page.content is [PdfIndirect(num)] else { return false }
  let ops = edited.parse_content_ops_with_resources(
    page.resources,
    page.content,
  )
  guard ops.length() > paint.start && ops.last() is Some(Op_ET) else {
    return false
  }
  let restored = paint.prefix.to_owned()
  restored.append(ops[paint.start:ops.length() - 1])
  restored.append(paint.suffix)
  edited.add_object_given_number(num, @pdf.pdf_content_stream_of_ops(restored))
  edited.remove_unreferenced()
  true
}
