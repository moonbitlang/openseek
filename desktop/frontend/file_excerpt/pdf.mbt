// Single-page PDF partial excerpt extractor: loads ONLY the requested page
// via PDF.js `getPage(N)` + `getTextContent()`, immediately destroys the PDF
// document, and delegates slicing/focus to shared `slice_doc_blocks`.

///|
/// Slice already-extracted reading-order text blocks from a single PDF page.
pub fn extract_pdf_blocks(
  excerpt : @workspace_file_ref.FileExcerptRef,
  page_number : Int32,
  total_pages : Int32,
  blocks : Array[String],
) -> Result[ExcerptContent, String] {
  let clean = blocks
    .iter()
    .map(normalize_ws)
    .filter(s => !s.is_empty())
    .map(s => RawParagraph(runs=[InlineRun::plain(s)], bullet=None))
    .collect()
  guard !clean.is_empty() else {
    return Err("Page \{page_number} contains no selectable text")
  }
  let (start_block, end_block) = match excerpt.anchor() {
    Some(PdfPage(block_start~, block_end~, ..)) => (block_start, block_end)
    _ => (None, None)
  }
  let (ts, te) = match start_block {
    Some(s) => {
      let si = (s - 1).clamp(min=0, max=clean.length() - 1)
      let ei = match end_block {
        Some(e) if e >= s => (e - 1).clamp(min=si, max=clean.length() - 1)
        _ => si
      }
      (si, ei)
    }
    None => {
      let mut hit : Int32? = None
      if excerpt.focus is Some(spec) {
        for idx, b in clean {
          if match_focus_span(b.plain_text(), spec) is Some(_) {
            hit = Some(idx)
            break
          }
        }
      }
      match hit {
        Some(idx) => (idx, idx)
        None => (0, (clean.length() - 1).min(3))
      }
    }
  }
  let loc = match (start_block, end_block) {
    (Some(s), Some(e)) if e > s =>
      "p. \{page_number}/\{total_pages} · b[\{s}]–b[\{e}]"
    (Some(s), _) => "p. \{page_number}/\{total_pages} · b[\{s}]"
    _ => "p. \{page_number}/\{total_pages}"
  }
  let ctx = excerpt.context.unwrap_or(1).clamp(min=0, max=4)
  Ok(
    slice_doc_blocks(
      clean,
      ts,
      te,
      ctx,
      excerpt.focus,
      resolved_location=Some(loc),
      plain_when_unfocused=start_block is None,
    ),
  )
}

///|
// language = javascript
extern "js" fn js_extract_pdf_page_blocks(
  bytes : Bytes,
  page_number : Int32,
  pdfjs_url : String,
) -> @js_async.Promise[String] =
  #|async (bytes, pageNumber, pdfjsUrl) => {
  #|  try {
  #|    const mod = await import(pdfjsUrl);
  #|    if (mod.GlobalWorkerOptions && !mod.GlobalWorkerOptions.workerSrc) {
  #|      mod.GlobalWorkerOptions.workerSrc = new URL("./pdf.worker.js", new URL(pdfjsUrl, location.href)).href;
  #|    }
  #|    let doc = null;
  #|    try {
  #|      doc = await mod.getDocument({ data: bytes.slice(), isEvalSupported: false, disableFontFace: true, useSystemFonts: true }).promise;
  #|      const total = doc.numPages | 0;
  #|      if (pageNumber < 1 || pageNumber > total) return JSON.stringify({ error: `Page ${pageNumber} out of range (1..${total})` });
  #|      const page = await doc.getPage(pageNumber);
  #|      const tc = await page.getTextContent({ includeMarkedContent: false });
  #|      const lines = [];
  #|      let cur = null;
  #|      for (const item of tc.items || []) {
  #|        const str = typeof item.str === "string" ? item.str : "";
  #|        const tr = Array.isArray(item.transform) ? item.transform : [1, 0, 0, 1, 0, 0];
  #|        const x = Number(tr[4]) || 0, y = Number(tr[5]) || 0, h = Math.max(Math.abs(Number(item.height) || Number(tr[3]) || 10), 6);
  #|        if (!str && !item.hasEOL) continue;
  #|        if (!cur || Math.abs(cur.y - y) > Math.max(cur.h, h) * 0.55) {
  #|          if (cur && cur.text.trim()) lines.push(cur);
  #|          cur = { y, h, endX: x + (Number(item.width) || 0), text: str };
  #|        } else {
  #|          if (x - cur.endX > Math.max(cur.h, h) * 0.25 && !cur.text.endsWith(" ") && !str.startsWith(" ")) cur.text += " ";
  #|          cur.text += str;
  #|          cur.endX = Math.max(cur.endX, x + (Number(item.width) || 0));
  #|          cur.h = Math.max(cur.h, h);
  #|        }
  #|        if (item.hasEOL && cur) { if (cur.text.trim()) lines.push(cur); cur = null; }
  #|      }
  #|      if (cur && cur.text.trim()) lines.push(cur);
  #|      const blocks = [];
  #|      let para = "", prev = null;
  #|      for (const line of lines) {
  #|        const text = line.text.trim();
  #|        if (!text) continue;
  #|        if (prev && Math.abs(prev.y - line.y) > Math.max(prev.h, line.h, 8) * 1.75) {
  #|          if (para) blocks.push(para);
  #|          para = text;
  #|        } else {
  #|          para = para ? `${para} ${text}` : text;
  #|        }
  #|        prev = line;
  #|      }
  #|      if (para) blocks.push(para);
  #|      return JSON.stringify({ pages: total, blocks });
  #|    } finally {
  #|      if (doc && typeof doc.destroy === "function") try { await doc.destroy(); } catch {}
  #|    }
  #|  } catch (err) {
  #|    if (err && err.name === "PasswordException") return JSON.stringify({ error: "Password-protected PDF" });
  #|    return JSON.stringify({ error: String(err && err.message ? err.message : err) });
  #|  }
  #|}

///|
/// Extract a bounded single-page PDF excerpt on demand (zero canvas layout).
pub async fn extract_pdf_async(
  bytes : Bytes,
  excerpt : @workspace_file_ref.FileExcerptRef,
  pdfjs_url~ : String = "/assets/vendor/pdfjs/build/pdf.js",
) -> Result[ExcerptContent, String] {
  let page_number = match excerpt.anchor() {
    Some(PdfPage(page~, ..)) => page
    None if excerpt.start is None => 1
    _ => return Err("Unsupported PDF location: \{excerpt.start.unwrap_or("")}")
  }
  let raw_json = @js_async.Promise::wait(
    js_extract_pdf_page_blocks(bytes, page_number, pdfjs_url),
  ) catch {
    err => return Err("Failed to load PDF excerpt: \{err}")
  }
  let parsed = @json.parse(raw_json) catch {
    _ => return Err("Malformed PDF extraction result")
  }
  match parsed {
    { "error": String(msg), .. } => Err(msg)
    { "pages": Number(pages, ..), "blocks": Array(raw_blocks), .. } => {
      let blocks : Array[String] = []
      for item in raw_blocks {
        if item is String(s) {
          blocks.push(s)
        }
      }
      extract_pdf_blocks(excerpt, page_number, pages.to_int(), blocks)
    }
    _ => Err("Malformed PDF extraction result")
  }
}
