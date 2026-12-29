///|
const PdfManualEditsHeader : String = "The user edited text in the PDF preview. Source updates are unconfirmed. Before regenerating an affected PDF, check its source if available and preserve these edits. Any listed source paths are hints."

///|
const LegacyPdfManualEditsHeader : String = "The user manually modified text directly in the PDF preview panel, and these edits could not be written back to the Typst source automatically. Before editing or recompiling the Typst source, incorporate these text updates so they are not overwritten:"

///|
let pdf_manual_edit_line_pattern : Regex = re"^<pdf_edit pdf=\"(?<pdf>[^\"]*)\"(?: typst=\"(?<typst>[^\"]*)\")? page=\"(?<page>[0-9]+)\"(?: block=\"(?<block>[^\"]*)\")? original=\"(?<original>[^\"]*)\" updated=\"(?<updated>[^\"]*)\"/>$"

///|
/// Hide edit envelopes in conversations saved by older clients.
pub fn strip_pdf_manual_edits(content : String) -> String {
  let normalized = if content.has_prefix("<pdf_manual_edits>\r\n") {
    content.replace_all(old="\r\n", new="\n")
  } else {
    content
  }
  guard normalized.has_prefix("<pdf_manual_edits>\n") else { return content }
  let lines = normalized.split("\n").map(line => line.to_owned()).collect()
  guard lines.length() >= 4 &&
    lines[0] == "<pdf_manual_edits>" &&
    (lines[1] == PdfManualEditsHeader || lines[1] == LegacyPdfManualEditsHeader) &&
    lines[2:].search("</pdf_manual_edits>") is Some(rel_close) else {
    return content
  }
  let close_idx = 2 + rel_close
  guard close_idx > 2 else { return content }
  for line in lines[2:close_idx] {
    guard pdf_manual_edit_line_pattern.execute(line) is Some(matched) &&
      matched.named_group("page") is Some(page_raw) else {
      return content
    }
    let page = @string.parse_int(page_raw) catch { _ => return content }
    guard page >= 1 else { return content }
  }
  let mut rest_idx = close_idx + 1
  while rest_idx < lines.length() && lines[rest_idx].is_empty() {
    rest_idx += 1
  }
  if rest_idx >= lines.length() {
    ""
  } else {
    lines[rest_idx:].join("\n")
  }
}
