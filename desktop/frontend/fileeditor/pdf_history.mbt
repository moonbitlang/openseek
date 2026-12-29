///|
let max_pdf_undo_history : Int32 = 24

///|
fn push_pdf_undo_snapshot(
  stack : Array[PdfHistoryEntry],
  snapshot : PdfHistoryEntry,
) -> Array[PdfHistoryEntry] {
  let start = (stack.length() + 1 - max_pdf_undo_history).max(0)
  [..stack[start:], snapshot]
}

///|
fn PdfDocument::history_target(
  self : PdfDocument,
  kind : PdfEditHistoryKind,
) -> PdfHistoryEntry? {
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
  new_bytes : Bytes,
  typst_sync : @protocol.PdfTypstSync,
  pdf_display_path : String,
) -> (
  Array[PdfHistoryEntry],
  Array[PdfHistoryEntry],
  @mention_context.PdfEditUpdate?,
) {
  let (patches, sources, synced) = match typst_sync {
    TypstSynced(patches~) => (patches, None, true)
    TypstFallback(source_files~) => ([], Some(source_files), false)
    NoTypstSource => ([], None, false)
  }
  let (undo, redo, edit) = match write {
    Saving([first, ..], ..) if new_bytes != document.bytes => {
      let draft = first.draft()
      let entry : PdfHistoryEntry = {
        bytes: document.bytes,
        typst_patches: patches,
        edit: {
          pdf: pdf_display_path,
          page: draft.page,
          block_id: Some(draft.line_id),
          original: draft.original,
          updated: draft.text,
          typst_sources: sources.unwrap_or([]),
        },
      }
      (push_pdf_undo_snapshot(document.undo_stack, entry), [], entry.edit)
    }
    Restoring(kind, ..) => {
      guard document.history_target(kind) is Some(entry) else {
        return (document.undo_stack, document.redo_stack, None)
      }
      let edit = {
        ..entry.edit,
        typst_sources: sources.unwrap_or(entry.edit.typst_sources),
      }
      let snapshot = { ..entry, bytes: document.bytes, edit, }
      match kind {
        PdfHistoryUndo =>
          (
            document.undo_stack[:document.undo_stack.length() - 1].to_owned(),
            push_pdf_undo_snapshot(document.redo_stack, snapshot),
            { ..edit, original: edit.updated, updated: edit.original, },
          )
        PdfHistoryRedo =>
          (
            push_pdf_undo_snapshot(document.undo_stack, snapshot),
            document.redo_stack[:document.redo_stack.length() - 1].to_owned(),
            edit,
          )
      }
    }
    _ => return (document.undo_stack, document.redo_stack, None)
  }
  let update : @mention_context.PdfEditUpdate? = if edit.original ==
    edit.updated {
    None
  } else if synced {
    Some(Synced(edit))
  } else {
    Some(Pending(edit))
  }
  (undo, redo, update)
}
