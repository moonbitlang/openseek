///|
let max_pdf_undo_history : Int32 = 24

///|
fn push_pdf_undo_snapshot(
  stack : Array[(Int32, Bytes)],
  snapshot : (Int32, Bytes),
) -> Array[(Int32, Bytes)] {
  let next = stack.copy()
  if next.length() >= max_pdf_undo_history {
    ignore(next.remove(0))
  }
  next.push(snapshot)
  next
}

///|
fn pop_pdf_history_snapshot(
  stack : Array[(Int32, Bytes)],
) -> Array[(Int32, Bytes)] {
  if stack.is_empty() {
    return []
  }
  let next = stack.copy()
  ignore(next.pop())
  next
}

///|
fn PdfDocument::history_after_write(
  document : PdfDocument,
  page : Int32,
  new_bytes : Bytes,
) -> (Array[(Int32, Bytes)], Array[(Int32, Bytes)]) {
  let history_kind = match document.write {
    Restoring(_, kind) => kind
    _ => PdfHistoryEdit
  }
  match history_kind {
    PdfHistoryEdit =>
      if new_bytes != document.bytes {
        (
          push_pdf_undo_snapshot(document.undo_stack, (page, document.bytes)),
          [],
        )
      } else {
        (document.undo_stack, document.redo_stack)
      }
    PdfHistoryUndo =>
      (
        pop_pdf_history_snapshot(document.undo_stack),
        push_pdf_undo_snapshot(document.redo_stack, (page, document.bytes)),
      )
    PdfHistoryRedo =>
      (
        push_pdf_undo_snapshot(document.undo_stack, (page, document.bytes)),
        pop_pdf_history_snapshot(document.redo_stack),
      )
  }
}
