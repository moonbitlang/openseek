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
  original : PdfBlock,
) -> PdfLayoutPage? raise @pdfcore.PdfError {
  guard doc.pages_of_pagetree() is [page] else { return None }
  let ops = doc.parse_content_ops_with_resources(page.resources, page.content)
  let line = original.raw
  let mut lo = ops.length()
  let mut hi = -1
  for id in line.line_ids {
    guard pdf_show_range(id) is Some((a, b)) else { return None }
    guard a >= 0 &&
      b >= a &&
      b < ops.length() &&
      ops[a] is (Op_Tj(_) | Op_TJ(_)) &&
      ops[b] is (Op_Tj(_) | Op_TJ(_)) else {
      return None
    }
    lo = lo.min(a)
    hi = hi.max(b)
  }
  guard hi >= lo else { return None }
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
    block.line_ids.length() == line.line_ids.length() &&
    block.line_ids is [first, ..] &&
    pdf_show_range(first) is Some((start, _)) &&
    start == paint.start &&
    pdf_block_matches(block, line) else {
    return None
  }
  Some({
    original,
    doc: isolated,
    line_ids: block.line_ids,
    paint: Some(paint),
  })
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
