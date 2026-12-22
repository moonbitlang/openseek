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
fn PdfDocument::history_target(
  self : PdfDocument,
  kind : PdfEditHistoryKind,
) -> (Int32, Bytes)? {
  match kind {
    PdfHistoryUndo => self.undo_stack.last()
    PdfHistoryRedo => self.redo_stack.last()
  }
}

///|
// Keep the latest shortcut while a write is in flight. Resolve its snapshot
// only after every preceding edit has been persisted.
fn PdfDocument::request_history(
  self : PdfDocument,
  write : PdfWriteState,
  kind : PdfEditHistoryKind,
) -> PdfWriteState {
  match write {
    Saving(started, queue, ..) => Saving(started, queue, after=Some(kind))
    Restoring(started, current, ..) =>
      Restoring(started, current, after=Some(kind))
    Idle =>
      if self.history_target(kind) is Some(_) {
        Restoring(self.generation, kind, after=None)
      } else {
        Idle
      }
  }
}

///|
fn PdfDocument::history_after_write(
  document : PdfDocument,
  write : PdfWriteState,
  page : Int32,
  new_bytes : Bytes,
) -> (Array[(Int32, Bytes)], Array[(Int32, Bytes)]) {
  match write {
    Idle | Saving(_, _, ..) =>
      if new_bytes != document.bytes {
        (
          push_pdf_undo_snapshot(document.undo_stack, (page, document.bytes)),
          [],
        )
      } else {
        (document.undo_stack, document.redo_stack)
      }
    Restoring(_, PdfHistoryUndo, ..) =>
      (
        pop_pdf_history_snapshot(document.undo_stack),
        push_pdf_undo_snapshot(document.redo_stack, (page, document.bytes)),
      )
    Restoring(_, PdfHistoryRedo, ..) =>
      (
        push_pdf_undo_snapshot(document.undo_stack, (page, document.bytes)),
        pop_pdf_history_snapshot(document.redo_stack),
      )
  }
}
