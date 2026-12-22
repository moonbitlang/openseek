///|
let max_pdf_undo_history : Int32 = 24

///|
fn push_pdf_undo_snapshot(
  stack : Array[(Int32, Bytes)],
  snapshot : (Int32, Bytes),
) -> Array[(Int32, Bytes)] {
  let start = (stack.length() + 1 - max_pdf_undo_history).max(0)
  [..stack[start:], snapshot]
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
// Resolve each shortcut only once the preceding write has settled.
fn PdfDocument::next_history(
  self : PdfDocument,
  pending : Array[PdfEditHistoryKind],
) -> PdfWriteState {
  for i, kind in pending {
    if self.history_target(kind) is Some(_) {
      return Restoring(kind, after=pending[i + 1:].to_owned())
    }
  }
  Idle
}

///|
fn PdfDocument::request_history(
  self : PdfDocument,
  write : PdfWriteState,
  kind : PdfEditHistoryKind,
) -> PdfWriteState {
  match write {
    Saving(queue, after~) => Saving(queue, after=[..after, kind])
    Restoring(current, after~) => Restoring(current, after=[..after, kind])
    Idle => self.next_history([kind])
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
    Idle | Saving(_, ..) =>
      if new_bytes != document.bytes {
        (
          push_pdf_undo_snapshot(document.undo_stack, (page, document.bytes)),
          [],
        )
      } else {
        (document.undo_stack, document.redo_stack)
      }
    Restoring(PdfHistoryUndo, ..) =>
      (
        document.undo_stack[:document.undo_stack.length() - 1].to_owned(),
        push_pdf_undo_snapshot(document.redo_stack, (page, document.bytes)),
      )
    Restoring(PdfHistoryRedo, ..) =>
      (
        push_pdf_undo_snapshot(document.undo_stack, (page, document.bytes)),
        document.redo_stack[:document.redo_stack.length() - 1].to_owned(),
      )
  }
}
