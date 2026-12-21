// Single-page PDF partial excerpt extractor: loads ONLY `getPage(N)` +
// `getTextContent()`, destroys both document and loading task immediately,
// and delegates slicing to shared `slice_doc_blocks`.

///|
/// Slice already-extracted reading-order text blocks from a single PDF page.
fn extract_pdf_blocks(
  excerpt : @workspace_file_ref.FileExcerptRef,
  page_number : Int32,
  total_pages : Int32,
  blocks : Array[String],
) -> Result[ExcerptContent, String] {
  let clean = blocks
    .iter()
    .map(normalize_ws)
    .filter(s => !s.is_empty())
    .map(s => Paragraph(runs=[InlineRun::plain(s)], bullet=None))
    .collect()
  guard !clean.is_empty() else {
    return Err("Page \{page_number} contains no selectable text")
  }
  let (start_block, end_block) = match parse_anchor(excerpt) {
    Some(PdfPage(block_start~, block_end~, ..)) => (block_start, block_end)
    None if !has_explicit_bounds(excerpt) => (None, None)
    _ => return Err("Unsupported PDF excerpt location")
  }
  let (ts, te) = match start_block {
    Some(s) => {
      guard s <= clean.length() else {
        return Err("Block b[\{s}] out of range on page \{page_number}")
      }
      let si = s - 1
      let ei = match end_block {
        Some(e) if e >= s => (e - 1).clamp(min=si, max=clean.length() - 1)
        _ => si
      }
      (si, ei)
    }
    None => {
      let hit = excerpt.focus.bind(spec => {
        for idx, b in clean {
          if match_focus_span(b.plain_text(), spec) is Some(_) {
            return Some(idx)
          }
        }
        None
      })
      match hit {
        Some(idx) => (idx, idx)
        None => (0, (clean.length() - 1).min(3))
      }
    }
  }
  Ok(
    slice_doc_blocks(
      clean,
      ts,
      te,
      excerpt.context.unwrap_or(1).clamp(min=0, max=4),
      excerpt.focus,
      location=Some(PdfLocation(page=page_number, total=Some(total_pages))),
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
  #|  let loadingTask = null;
  #|  let doc = null;
  #|  let page = null;
  #|  try {
  #|    const mod = await import(pdfjsUrl);
  #|    const scriptUrl = new URL(pdfjsUrl, location.href);
  #|    const pdfBase = new URL("../", scriptUrl).href;
  #|    if (mod.GlobalWorkerOptions && !mod.GlobalWorkerOptions.workerSrc && scriptUrl.origin === location.origin) {
  #|      mod.GlobalWorkerOptions.workerSrc = new URL("./pdf.worker.js", scriptUrl).href;
  #|    }
  #|    loadingTask = mod.getDocument({
  #|      data: bytes.slice(),
  #|      cMapUrl: new URL("./cmaps/", pdfBase).href,
  #|      cMapPacked: true,
  #|      standardFontDataUrl: new URL("./standard_fonts/", pdfBase).href,
  #|      enableXfa: false,
  #|      isEvalSupported: false,
  #|      disableFontFace: true,
  #|      useSystemFonts: true,
  #|    });
  #|    doc = await loadingTask.promise;
  #|    const total = doc.numPages | 0;
  #|    if (pageNumber < 1 || pageNumber > total) {
  #|      return JSON.stringify({ error: `Page ${pageNumber} out of range (1..${total})` });
  #|    }
  #|    page = await doc.getPage(pageNumber);
  #|    const tc = await page.getTextContent({ includeMarkedContent: false });
  #|    const lines = [];
  #|    let cur = null;
  #|    for (const item of tc.items || []) {
  #|      const rawStr = typeof item.str === "string" ? item.str : "";
  #|      const str = typeof rawStr.toWellFormed === "function" ? rawStr.toWellFormed() : rawStr;
  #|      const tr = Array.isArray(item.transform) ? item.transform : [1, 0, 0, 1, 0, 0];
  #|      const x = Number(tr[4]) || 0, y = Number(tr[5]) || 0, h = Math.max(Math.abs(Number(item.height) || Number(tr[3]) || 10), 6);
  #|      if (!str && !item.hasEOL) continue;
  #|      if (!cur || Math.abs(cur.y - y) > Math.max(cur.h, h) * 0.55) {
  #|        if (cur && cur.text.trim()) lines.push(cur);
  #|        cur = { y, h, endX: x + (Number(item.width) || 0), text: str };
  #|      } else {
  #|        if (x - cur.endX > Math.max(cur.h, h) * 0.25 && !cur.text.endsWith(" ") && !str.startsWith(" ")) cur.text += " ";
  #|        cur.text += str;
  #|        cur.endX = Math.max(cur.endX, x + (Number(item.width) || 0));
  #|        cur.h = Math.max(cur.h, h);
  #|      }
  #|      if (item.hasEOL && cur) { if (cur.text.trim()) lines.push(cur); cur = null; }
  #|    }
  #|    if (cur && cur.text.trim()) lines.push(cur);
  #|    const blocks = [];
  #|    let para = "", prev = null;
  #|    for (const line of lines) {
  #|      const text = line.text.trim();
  #|      if (!text) continue;
  #|      if (prev && Math.abs(prev.y - line.y) > Math.max(prev.h, line.h, 8) * 1.75) {
  #|        if (para) blocks.push(para);
  #|        para = text;
  #|      } else {
  #|        para = para ? `${para} ${text}` : text;
  #|      }
  #|      prev = line;
  #|    }
  #|    if (para) blocks.push(para);
  #|    return JSON.stringify({ pages: total, blocks });
  #|  } catch (err) {
  #|    if (err && err.name === "PasswordException") return JSON.stringify({ error: "Password-protected PDF" });
  #|    return JSON.stringify({ error: String(err && err.message ? err.message : err) });
  #|  } finally {
  #|    if (page && typeof page.cleanup === "function") try { page.cleanup(); } catch {}
  #|    if (doc && typeof doc.destroy === "function") try { await doc.destroy(); } catch {}
  #|    if (loadingTask && typeof loadingTask.destroy === "function") try { await loadingTask.destroy(); } catch {}
  #|  }
  #|}

///|
fn is_safe_same_origin_asset_base(base : String) -> Bool {
  guard !base.is_empty() && base.has_prefix("/") && !base.has_prefix("//") else {
    return false
  }
  for ch in base {
    let code = ch.to_int()
    if code <= 0x20 || code == 0x7F || ch == '\\' || ch == '?' || ch == '#' {
      return false
    }
  }
  for seg in base.split("/") {
    if seg == ".." {
      return false
    }
  }
  true
}

///|
fn resolve_pdfjs_url(pdfjs_url : String, asset_base : String) -> String {
  let mut end = asset_base.length()
  while end > 0 && asset_base.code_unit_at(end - 1) == '/' {
    end -= 1
  }
  let base = asset_base[0:end].to_owned()
  if is_safe_same_origin_asset_base(base) && pdfjs_url.has_prefix("/assets/") {
    "\{base}\{pdfjs_url}"
  } else {
    pdfjs_url
  }
}

///|
// language = javascript
extern "js" fn current_asset_base() -> String =
  #|() => typeof globalThis.__OPENSEEK_ASSET_BASE__ === "string" ? globalThis.__OPENSEEK_ASSET_BASE__ : ""

///|
/// Extract a bounded single-page PDF excerpt on demand (zero canvas layout).
async fn extract_pdf_async(
  bytes : Bytes,
  excerpt : @workspace_file_ref.FileExcerptRef,
  pdfjs_url~ : String = "/assets/vendor/pdfjs/build/pdf.js",
) -> Result[ExcerptContent, String] {
  let page_number = match parse_anchor(excerpt) {
    Some(PdfPage(page~, ..)) => page
    None if !has_explicit_bounds(excerpt) => 1
    _ => return Err("Unsupported PDF location")
  }
  let resolved_url = resolve_pdfjs_url(pdfjs_url, current_asset_base())
  let raw_json = @js_async.Promise::wait(
    js_extract_pdf_page_blocks(bytes, page_number, resolved_url),
  ) catch {
    _ => return Err("Failed to load PDF excerpt")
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
