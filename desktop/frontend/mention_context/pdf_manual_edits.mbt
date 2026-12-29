// Carry saved PDF text changes into the next prompt unless their source
// update was confirmed. Keep the envelope out of user-visible messages.

///|
#derive(Eq, Debug)
pub(all) struct PdfManualEdit {
  pdf : String
  typst_sources : Array[String]
  page : Int32
  block_id : String?
  original : String
  updated : String
}

///|
/// Only pending edits go into prompts. A confirmed source write can also
/// settle a previous pending edit of the same passage.
#derive(Eq, Debug)
pub(all) enum PdfEditUpdate {
  Pending(PdfManualEdit)
  Synced(PdfManualEdit)
}

///|
fn PdfManualEdit::continues(
  self : PdfManualEdit,
  prior : PdfManualEdit,
) -> Bool {
  self.pdf == prior.pdf &&
  self.page == prior.page &&
  self.block_id is Some(_) &&
  self.block_id == prior.block_id &&
  self.original == prior.updated
}

///|
pub fn PdfEditUpdate::apply(
  self : PdfEditUpdate,
  edits : Array[PdfManualEdit],
) -> Array[PdfManualEdit] {
  match self {
    Pending(edit) => compose_pdf_manual_edit(edits, edit)
    Synced(edit) => {
      // A submission can separate consecutive edits to one block.
      let remaining = edits.copy()
      let mut current = edit
      for i = edits.length() - 1; i >= 0; i = i - 1 {
        if current.continues(edits[i]) {
          current = edits[i]
          ignore(remaining.remove(i))
        }
      }
      remaining
    }
  }
}

///|
const PdfManualEditsHeader : String = "The user edited text in the PDF preview. Source updates are unconfirmed. Before regenerating an affected PDF, check its source if available and preserve these edits. Any listed source paths are hints."

///|
const LegacyPdfManualEditsHeader : String = "The user manually modified text directly in the PDF preview panel, and these edits could not be written back to the Typst source automatically. Before editing or recompiling the Typst source, incorporate these text updates so they are not overwritten:"

///|
let pdf_manual_edit_line_pattern : Regex = re"^<pdf_edit pdf=\"(?<pdf>[^\"]*)\"(?: typst=\"(?<typst>[^\"]*)\")? page=\"(?<page>[0-9]+)\"(?: block=\"(?<block>[^\"]*)\")? original=\"(?<original>[^\"]*)\" updated=\"(?<updated>[^\"]*)\"/>$"

///|
/// Compose one new PDF text transition `(original -> updated)` onto the
/// unsent queue. Sequential edits to the same passage coalesce (`A -> B` then
/// `B -> C` becomes `A -> C`), and reverting back to `A` cancels the entry out.
pub fn compose_pdf_manual_edit(
  existing : Array[PdfManualEdit],
  next : PdfManualEdit,
) -> Array[PdfManualEdit] {
  if next.original == next.updated {
    return existing.copy()
  }
  let result = existing.copy()
  for i = result.length() - 1; i >= 0; i = i - 1 {
    let cur = result[i]
    if next.continues(cur) {
      let typst_sources = if next.typst_sources.is_empty() {
        cur.typst_sources
      } else {
        next.typst_sources
      }
      if cur.original == next.updated {
        ignore(result.remove(i))
      } else {
        result[i] = { ..cur, typst_sources, updated: next.updated, }
      }
      return result
    }
  }
  result.push(next)
  result
}

///|
pub fn compose_pdf_manual_edits(
  base : Array[PdfManualEdit],
  more : Array[PdfManualEdit],
) -> Array[PdfManualEdit] {
  let mut acc = base.copy()
  for edit in more {
    acc = compose_pdf_manual_edit(acc, edit)
  }
  acc
}

///|
/// Prepend `<pdf_manual_edits>...</pdf_manual_edits>` to `prompt` when `edits`
/// is non-empty.
pub fn prepend_pdf_manual_edits(
  edits : Array[PdfManualEdit],
  prompt : String,
) -> String {
  if edits.is_empty() {
    return prompt
  }
  let out = StringBuilder()
  out <+ "<pdf_manual_edits>\n"
  out <+ "\{PdfManualEditsHeader}\n"
  for edit in edits {
    let pdf = MentionAttribute::encode(edit.pdf).wire
    out <+ "<pdf_edit pdf=\"\{pdf}\""
    if !edit.typst_sources.is_empty() {
      let typst = MentionAttribute::encode(edit.typst_sources.join(", ")).wire
      out <+ " typst=\"\{typst}\""
    }
    out <+ " page=\"\{edit.page}\""
    if edit.block_id is Some(id) {
      out <+ " block=\"\{MentionAttribute::encode(id).wire}\""
    }
    let original = MentionAttribute::encode(edit.original).wire
    let updated = MentionAttribute::encode(edit.updated).wire
    out <+ " original=\"\{original}\" updated=\"\{updated}\"/>\n"
  }
  out <+ "</pdf_manual_edits>"
  if prompt.is_empty() {
    out.to_string()
  } else {
    "\{out.to_string()}\n\n\{prompt}"
  }
}

///|
/// Split a leading `<pdf_manual_edits>` block from `content`, returning the
/// parsed edits and the remaining user-authored prompt text. Malformed blocks
/// leave `content` untouched.
pub fn split_pdf_manual_edits(
  content : String,
) -> (Array[PdfManualEdit], String) {
  let normalized = if content.has_prefix("<pdf_manual_edits>\r\n") {
    content.replace_all(old="\r\n", new="\n")
  } else {
    content
  }
  guard normalized.has_prefix("<pdf_manual_edits>\n") else {
    return ([], content)
  }
  let lines = normalized.split("\n").map(line => line.to_owned()).collect()
  guard lines.length() >= 4 &&
    lines[0] == "<pdf_manual_edits>" &&
    (lines[1] == PdfManualEditsHeader || lines[1] == LegacyPdfManualEditsHeader) &&
    lines[2:].search("</pdf_manual_edits>") is Some(rel_close) else {
    return ([], content)
  }
  let close_idx = 2 + rel_close
  guard close_idx > 2 else { return ([], content) }
  let edits : Array[PdfManualEdit] = []
  for line in lines[2:close_idx] {
    guard pdf_manual_edit_line_pattern.execute(line) is Some(matched) &&
      matched.named_group("pdf") is Some(pdf) &&
      matched.named_group("page") is Some(page_raw) &&
      matched.named_group("original") is Some(original) &&
      matched.named_group("updated") is Some(updated) else {
      return ([], content)
    }
    let page = @string.parse_int(page_raw) catch { _ => return ([], content) }
    guard page >= 1 else { return ([], content) }
    let decoded_typst = matched
      .named_group("typst")
      .map_or("", raw => MentionAttribute::decode(raw.to_owned()))
    let typst_sources = if decoded_typst.is_empty() {
      []
    } else {
      decoded_typst
      .split(", ")
      .map(part => part.to_owned())
      .filter(part => !part.is_empty())
      .collect()
    }
    edits.push({
      pdf: MentionAttribute::decode(pdf.to_owned()),
      typst_sources,
      page,
      block_id: matched
      .named_group("block")
      .map(id => MentionAttribute::decode(id.to_owned())),
      original: MentionAttribute::decode(original.to_owned()),
      updated: MentionAttribute::decode(updated.to_owned()),
    })
  }
  let mut rest_idx = close_idx + 1
  while rest_idx < lines.length() && lines[rest_idx].is_empty() {
    rest_idx += 1
  }
  let remainder = if rest_idx >= lines.length() {
    ""
  } else {
    lines[rest_idx:].join("\n")
  }
  (edits, remainder)
}

///|
pub fn strip_pdf_manual_edits(content : String) -> String {
  split_pdf_manual_edits(content).1
}
