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
  page : Int32,
  new_bytes : Bytes,
  typst_sync : @protocol.PdfTypstSync,
  pdf_display_path : String,
) -> (
  Array[PdfHistoryEntry],
  Array[PdfHistoryEntry],
  @mention_context.PdfManualEdit?,
) {
  match write {
    Idle => (document.undo_stack, document.redo_stack, None)
    Saving(queue, ..) => {
      guard new_bytes != document.bytes else {
        return (document.undo_stack, document.redo_stack, None)
      }
      let (original_text, edited_text) = match queue {
        [first, ..] => (first.original.text, first.edit.segments.join(""))
        [] => ("", "")
      }
      let (typst_patches, fallback_sources, manual_edit) = match typst_sync {
        NoTypstSource => ([], [], None)
        TypstSynced(patches~) => (patches, [], None)
        TypstFallback(source_files~) =>
          (
            [],
            source_files,
            Some(@mention_context.PdfManualEdit::{
              pdf: pdf_display_path,
              typst_sources: source_files,
              page,
              original: original_text,
              updated: edited_text,
            }),
          )
      }
      let entry : PdfHistoryEntry = {
        page,
        bytes: document.bytes,
        typst_patches,
        original_text,
        edited_text,
        fallback_sources,
      }
      (push_pdf_undo_snapshot(document.undo_stack, entry), [], manual_edit)
    }
    Restoring(PdfHistoryUndo, ..) => {
      guard document.undo_stack.last() is Some(entry) else {
        return (document.undo_stack, document.redo_stack, None)
      }
      let sources = match typst_sync {
        TypstFallback(source_files~) => source_files
        _ => entry.fallback_sources
      }
      let manual_edit = if !sources.is_empty() &&
        entry.edited_text != entry.original_text {
        Some(@mention_context.PdfManualEdit::{
          pdf: pdf_display_path,
          typst_sources: sources,
          page: entry.page,
          original: entry.edited_text,
          updated: entry.original_text,
        })
      } else {
        None
      }
      (
        document.undo_stack[:document.undo_stack.length() - 1].to_owned(),
        push_pdf_undo_snapshot(document.redo_stack, {
          ..entry,
          bytes: document.bytes,
        }),
        manual_edit,
      )
    }
    Restoring(PdfHistoryRedo, ..) => {
      guard document.redo_stack.last() is Some(entry) else {
        return (document.undo_stack, document.redo_stack, None)
      }
      let sources = match typst_sync {
        TypstFallback(source_files~) => source_files
        _ => entry.fallback_sources
      }
      let manual_edit = if !sources.is_empty() &&
        entry.original_text != entry.edited_text {
        Some(@mention_context.PdfManualEdit::{
          pdf: pdf_display_path,
          typst_sources: sources,
          page: entry.page,
          original: entry.original_text,
          updated: entry.edited_text,
        })
      } else {
        None
      }
      (
        push_pdf_undo_snapshot(document.undo_stack, {
          ..entry,
          bytes: document.bytes,
        }),
        document.redo_stack[:document.redo_stack.length() - 1].to_owned(),
        manual_edit,
      )
    }
  }
}
