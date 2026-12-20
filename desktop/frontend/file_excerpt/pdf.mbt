// Single-page PDF partial excerpt extractor.
// Loads ONLY the requested page via PDF.js `getPage(N)` + `getTextContent()`,
// groups text items into reading-order paragraph blocks, and immediately
// destroys the PDF document — never renders a full PDF or creates canvases.

///|
fn parse_pdf_target(start : String?, end : String?) -> (Int32, Int32?, Int32?)? {
  guard start is Some(raw) else { return Some((1, None, None)) }
  let trimmed = raw.trim().to_owned()
  let (page_part, block_part) = match trimmed.split_once("/") {
    Some((a, b)) => (a.trim().to_owned(), Some(b.trim().to_owned()))
    None => (trimmed, None)
  }
  let page = if parse_indexed_token(page_part, "page") is Some(n) {
    n
  } else if page_part.strip_prefix("page:") is Some(rest) &&
    parse_pos_int(rest) is Some(n) {
    n
  } else if page_part.strip_prefix("page=") is Some(rest) &&
    parse_pos_int(rest) is Some(n) {
    n
  } else if page_part.strip_prefix("p") is Some(rest) &&
    !rest.has_prefix("[") &&
    parse_pos_int(rest) is Some(n) {
    n
  } else {
    return None
  }
  let parse_block = (text : String) => {
    let tail = match text.split_once("/") {
      Some((_, b)) => b.trim().to_owned()
      None => text.trim().to_owned()
    }
    if parse_indexed_token(tail, "b") is Some(n) {
      Some(n)
    } else if parse_indexed_token(tail, "block") is Some(n) {
      Some(n)
    } else if parse_indexed_token(tail, "p") is Some(n) {
      Some(n)
    } else {
      None
    }
  }
  Some((page, block_part.bind(parse_block), end.bind(parse_block)))
}

///|
/// Slice already-extracted reading-order text blocks from a single PDF page
/// with context and Option B focus highlighting.
pub fn extract_pdf_blocks(
  excerpt : @workspace_file_ref.FileExcerptRef,
  page_number : Int32,
  total_pages : Int32,
  blocks : Array[String],
) -> Result[ExcerptContent, String] {
  let clean_blocks = blocks
    .iter()
    .map(normalize_ws)
    .filter(s => !s.is_empty())
    .collect()
  guard !clean_blocks.is_empty() else {
    return Err("Page \{page_number} contains no selectable text")
  }
  let (_, start_block, end_block) = parse_pdf_target(excerpt.start, excerpt.end).unwrap_or(
    (page_number, None, None),
  )
  let ctx = excerpt.context.unwrap_or(1).clamp(min=0, max=4)
  let (target_start, target_end) = match start_block {
    Some(s) => {
      let s_idx = (s - 1).clamp(min=0, max=clean_blocks.length() - 1)
      let e_idx = match end_block {
        Some(e) if e >= s =>
          (e - 1).clamp(min=s_idx, max=clean_blocks.length() - 1)
        _ => s_idx
      }
      (s_idx, e_idx)
    }
    None =>
      // If `focus` is given without a specific block index, center on the
      // first matching block on this page!
      match excerpt.focus {
        Some(spec) => {
          let mut hit : Int32? = None
          for idx, text in clean_blocks {
            if match_focus_span(text, spec) is Some(_) {
              hit = Some(idx)
              break
            }
          }
          match hit {
            Some(idx) => (idx, idx)
            None =>
              (
                0,
                if clean_blocks.length() > 4 {
                  3
                } else {
                  clean_blocks.length() - 1
                },
              )
          }
        }
        None =>
          (
            0,
            if clean_blocks.length() > 4 {
              3
            } else {
              clean_blocks.length() - 1
            },
          )
      }
  }

  let win_start = if target_start > ctx { target_start - ctx } else { 0 }
  let win_end = if target_end + ctx < clean_blocks.length() {
    target_end + ctx
  } else {
    clean_blocks.length() - 1
  }

  let mut any_focus_matched = false
  if excerpt.focus is Some(spec) {
    for idx in target_start..<=target_end {
      if match_focus_span(clean_blocks[idx], spec) is Some(_) {
        any_focus_matched = true
        break
      }
    }
  }

  let out_blocks : Array[ExcerptBlock] = []
  let mut total_chars = 0
  let mut truncated = false
  for idx in win_start..<=win_end {
    if out_blocks.length() >= MaxExcerptBlocks ||
      total_chars >= MaxDocumentChars {
      truncated = true
      break
    }
    let is_target = idx >= target_start && idx <= target_end
    let active_focus = if is_target && any_focus_matched {
      excerpt.focus
    } else {
      None
    }
    let limit = if is_target { MaxParagraphChars } else { 220 }
    let (runs, matched, clipped) = apply_focus_to_text(
      clean_blocks[idx],
      active_focus,
      max_chars=limit,
    )
    if clipped {
      truncated = true
    }
    total_chars += flatten_runs_text(runs).length()
    let highlight_block = match (start_block, any_focus_matched) {
      (Some(_), _) => is_target
      (None, true) => matched
      (None, false) => false
    }
    out_blocks.push(
      Paragraph(runs~, bullet=None, target=highlight_block, has_focus=matched),
    )
  }
  if truncated {
    out_blocks.push(Ellipsis("…"))
  }
  let loc = match (start_block, end_block) {
    (Some(s), Some(e)) if e > s =>
      "p. \{page_number}/\{total_pages} · b[\{s}]–b[\{e}]"
    (Some(s), _) => "p. \{page_number}/\{total_pages} · b[\{s}]"
    _ => "p. \{page_number}/\{total_pages}"
  }
  Ok(
    Document(
      blocks=out_blocks,
      resolved_location=Some(loc),
      truncated~,
      focus_matched=any_focus_matched,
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
  #|    const workerUrl = new URL("./pdf.worker.js", new URL(pdfjsUrl, location.href)).href;
  #|    if (mod.GlobalWorkerOptions && !mod.GlobalWorkerOptions.workerSrc) {
  #|      mod.GlobalWorkerOptions.workerSrc = workerUrl;
  #|    }
  #|    const task = mod.getDocument({
  #|      data: bytes.slice(),
  #|      isEvalSupported: false,
  #|      disableFontFace: true,
  #|      useSystemFonts: true,
  #|    });
  #|    let doc = null;
  #|    try {
  #|      doc = await task.promise;
  #|      const total = doc.numPages | 0;
  #|      if (pageNumber < 1 || pageNumber > total) {
  #|        return JSON.stringify({ error: `Page ${pageNumber} out of range (1..${total})` });
  #|      }
  #|      const page = await doc.getPage(pageNumber);
  #|      const tc = await page.getTextContent({ includeMarkedContent: false });
  #|      const lines = [];
  #|      let current = null;
  #|      for (const item of tc.items || []) {
  #|        const str = typeof item.str === "string" ? item.str : "";
  #|        const tr = Array.isArray(item.transform) ? item.transform : [1, 0, 0, 1, 0, 0];
  #|        const x = Number(tr[4]) || 0;
  #|        const y = Number(tr[5]) || 0;
  #|        const h = Math.max(Math.abs(Number(item.height) || Number(tr[3]) || 10), 6);
  #|        if (str.length === 0 && !item.hasEOL) continue;
  #|        const sameLine = current && Math.abs(current.y - y) <= Math.max(current.h, h) * 0.55;
  #|        if (!sameLine) {
  #|          if (current && current.text.trim()) lines.push(current);
  #|          current = { y, h, x, endX: x + (Number(item.width) || 0), text: str };
  #|        } else {
  #|          const gap = x - current.endX;
  #|          if (gap > Math.max(current.h, h) * 0.25 && !current.text.endsWith(" ") && !str.startsWith(" ")) {
  #|            current.text += " ";
  #|          }
  #|          current.text += str;
  #|          current.endX = Math.max(current.endX, x + (Number(item.width) || 0));
  #|          current.h = Math.max(current.h, h);
  #|        }
  #|        if (item.hasEOL && current) {
  #|          if (current.text.trim()) lines.push(current);
  #|          current = null;
  #|        }
  #|      }
  #|      if (current && current.text.trim()) lines.push(current);
  #|      const blocks = [];
  #|      let para = "";
  #|      let prev = null;
  #|      for (const line of lines) {
  #|        const text = line.text.trim();
  #|        if (!text) continue;
  #|        if (prev) {
  #|          const dy = Math.abs(prev.y - line.y);
  #|          const lineH = Math.max(prev.h, line.h, 8);
  #|          if (dy > lineH * 1.75) {
  #|            if (para) blocks.push(para);
  #|            para = text;
  #|          } else {
  #|            para = para ? `${para} ${text}` : text;
  #|          }
  #|        } else {
  #|          para = text;
  #|        }
  #|        prev = line;
  #|      }
  #|      if (para) blocks.push(para);
  #|      return JSON.stringify({ pages: total, blocks });
  #|    } finally {
  #|      if (doc && typeof doc.destroy === "function") {
  #|        try { await doc.destroy(); } catch {}
  #|      }
  #|    }
  #|  } catch (err) {
  #|    const name = err && err.name ? String(err.name) : "";
  #|    if (name === "PasswordException") {
  #|      return JSON.stringify({ error: "Password-protected PDF" });
  #|    }
  #|    return JSON.stringify({ error: String(err && err.message ? err.message : err) });
  #|  }
  #|}

///|
/// Extract a bounded single-page excerpt from a PDF using on-demand PDF.js
/// text extraction (zero full-PDF rendering).
pub async fn extract_pdf_async(
  bytes : Bytes,
  excerpt : @workspace_file_ref.FileExcerptRef,
  pdfjs_url~ : String = "/assets/vendor/pdfjs/build/pdf.js",
) -> Result[ExcerptContent, String] {
  guard parse_pdf_target(excerpt.start, excerpt.end)
    is Some((page_number, _, _)) else {
    return Err("Unsupported PDF location: \{excerpt.start.unwrap_or("")}")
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
