// DOCX AST partial excerpt extractor.
// Decompresses ONLY `word/document.xml` (and optionally `word/styles.xml` for
// custom heading styles) via targeted ZIP central-directory lookup — never
// runs full-document pagination or unpacks embedded media.

///|
priv enum DocxBlock {
  DocxPara(
    para_ordinal~ : Int32,
    heading_level~ : Int32?,
    bullet~ : String?,
    runs~ : Array[InlineRun],
  )
  DocxTbl(table_ordinal~ : Int32, rows~ : Array[Array[String]])
}

///|
fn DocxBlock::plain_text(self : DocxBlock) -> String {
  match self {
    DocxPara(runs~, ..) => flatten_runs_text(runs)
    DocxTbl(rows~, ..) => rows.iter().map(row => row.join(" ")).join("\n")
  }
}

///|
fn DocxBlock::is_empty(self : DocxBlock) -> Bool {
  normalize_ws(self.plain_text()).is_empty()
}

///|
fn parse_heading_level_from_style(
  style_id : String,
  style_headings : Map[String, Int32],
) -> Int32? {
  if style_headings.get(style_id) is Some(level) {
    return Some(level)
  }
  let lower = ascii_lower(style_id.trim().to_owned())
  if style_headings.get(lower) is Some(level) {
    return Some(level)
  }
  if lower == "title" {
    return Some(1)
  }
  if lower == "subtitle" {
    return Some(2)
  }
  let rest = match lower.strip_prefix("heading") {
    Some(r) => Some(r.trim())
    None =>
      match lower.strip_prefix("toc") {
        Some(_) => None
        None => None
      }
  }
  if rest is Some(digits) && parse_pos_int(digits) is Some(n) && n <= 6 {
    return Some(n)
  }
  None
}

///|
fn parse_docx_style_headings(styles_xml : String) -> Map[String, Int32] {
  let out : Map[String, Int32] = Map([])
  guard parse_xml(styles_xml) is Some(root) else { return out }
  for style in root.children_named("style") {
    guard style.attr("styleId") is Some(id) && !id.is_empty() else { continue }
    let mut level : Int32? = None
    if style.child("pPr") is Some(ppr) &&
      ppr.child("outlineLvl") is Some(outline) &&
      outline.attr("val") is Some(val) {
      let parsed = @string.parse_int(val.trim(), radix=10) catch { _ => -1 }
      if parsed >= 0 && parsed <= 5 {
        level = Some(parsed + 1)
      }
    }
    if level is None &&
      style.child("name") is Some(name_el) &&
      name_el.attr("val") is Some(name_val) {
      let lower = ascii_lower(name_val.trim().to_owned())
      if lower == "title" {
        level = Some(1)
      } else if lower == "subtitle" {
        level = Some(2)
      } else if lower.strip_prefix("heading") is Some(rest) &&
        parse_pos_int(rest.trim()) is Some(n) &&
        n <= 6 {
        level = Some(n)
      }
    }
    if level is Some(lvl) {
      out[id] = lvl
      out[ascii_lower(id)] = lvl
    }
  }
  out
}

///|
fn xml_bool_prop(parent : XmlElement, tag : String) -> Bool {
  match parent.child(tag) {
    None => false
    Some(el) =>
      match el.attr("val") {
        Some(v) => {
          let lower = ascii_lower(v.trim().to_owned())
          lower != "0" && lower != "false" && lower != "none"
        }
        None => true
      }
  }
}

///|
fn collect_docx_run(run_el : XmlElement, out : Array[InlineRun]) -> Unit {
  let mut bold = false
  let mut italic = false
  let mut underline = false
  let mut strike = false
  let mut code = false
  if run_el.child("rPr") is Some(rpr) {
    bold = xml_bool_prop(rpr, "b") || xml_bool_prop(rpr, "bCs")
    italic = xml_bool_prop(rpr, "i") || xml_bool_prop(rpr, "iCs")
    underline = xml_bool_prop(rpr, "u")
    strike = xml_bool_prop(rpr, "strike") || xml_bool_prop(rpr, "dstrike")
    if rpr.child("rStyle") is Some(rs) && rs.attr("val") is Some(v) {
      let lower = ascii_lower(v)
      if lower.contains("code") || lower.contains("mono") {
        code = true
      }
    }
    if rpr.child("rFonts") is Some(rf) && rf.attr("ascii") is Some(font) {
      let lower = ascii_lower(font)
      if lower.contains("mono") ||
        lower.contains("consolas") ||
        lower.contains("courier") ||
        lower.contains("menlo") {
        code = true
      }
    }
  }
  let buf = StringBuilder()
  for node in run_el.children {
    if node is Element(el) {
      match el.local_name() {
        "t" | "delText" => buf.write_string(el.text_content())
        "tab" => buf.write_char(' ')
        "br" | "cr" => buf.write_char('\n')
        "noBreakHyphen" => buf.write_char('-')
        _ => ()
      }
    }
  }
  let text = buf.to_string()
  guard !text.is_empty() else { return }
  // Merge adjacent runs with identical formatting.
  if out is [.., last] &&
    last.bold == bold &&
    last.italic == italic &&
    last.underline == underline &&
    last.strike == strike &&
    last.code == code &&
    !last.highlight {
    out[out.length() - 1] = { ..last, text: last.text + text, }
  } else {
    out.push({
      text,
      bold,
      italic,
      underline,
      strike,
      code,
      highlight: false,
      syntax_class: None,
    })
  }
}

///|
fn collect_docx_paragraph_runs(
  container : XmlElement,
  out : Array[InlineRun],
) -> Unit {
  for node in container.children {
    if node is Element(el) {
      match el.local_name() {
        "r" => collect_docx_run(el, out)
        "hyperlink" | "ins" | "smartTag" | "fldSimple" =>
          collect_docx_paragraph_runs(el, out)
        "sdt" =>
          if el.child("sdtContent") is Some(content) {
            collect_docx_paragraph_runs(content, out)
          }
        _ => ()
      }
    }
  }
}

///|
fn parse_docx_paragraph(
  p_el : XmlElement,
  para_ordinal : Int32,
  style_headings : Map[String, Int32],
) -> DocxBlock {
  let mut heading_level : Int32? = None
  let mut bullet : String? = None
  if p_el.child("pPr") is Some(ppr) {
    if ppr.child("outlineLvl") is Some(outline) &&
      outline.attr("val") is Some(val) {
      let parsed = @string.parse_int(val.trim(), radix=10) catch { _ => -1 }
      if parsed >= 0 && parsed <= 5 {
        heading_level = Some(parsed + 1)
      }
    }
    if heading_level is None &&
      ppr.child("pStyle") is Some(pstyle) &&
      pstyle.attr("val") is Some(val) {
      heading_level = parse_heading_level_from_style(val, style_headings)
    }
    if heading_level is None && ppr.child("numPr") is Some(_) {
      bullet = Some("•")
    }
  }
  let runs : Array[InlineRun] = []
  collect_docx_paragraph_runs(p_el, runs)
  DocxPara(para_ordinal~, heading_level~, bullet~, runs~)
}

///|
fn parse_docx_table(tbl_el : XmlElement, table_ordinal : Int32) -> DocxBlock {
  let rows : Array[Array[String]] = []
  for tr in tbl_el.children_named("tr") {
    if rows.length() >= MaxSheetRows {
      break
    }
    let cells : Array[String] = []
    for tc in tr.children_named("tc") {
      if cells.length() >= MaxSheetCols {
        break
      }
      let parts : Array[String] = []
      for p in tc.children_named("p") {
        let runs : Array[InlineRun] = []
        collect_docx_paragraph_runs(p, runs)
        let text = normalize_ws(flatten_runs_text(runs))
        if !text.is_empty() {
          parts.push(text)
        }
      }
      cells.push(parts.join(" "))
    }
    if !cells.is_empty() {
      rows.push(cells)
    }
  }
  DocxTbl(table_ordinal~, rows~)
}

///|
fn collect_docx_body_blocks(
  container : XmlElement,
  style_headings : Map[String, Int32],
  blocks : Array[DocxBlock],
  para_count : Ref[Int32],
  table_count : Ref[Int32],
) -> Unit {
  for node in container.children {
    if node is Element(el) {
      match el.local_name() {
        "p" => {
          para_count.val += 1
          blocks.push(parse_docx_paragraph(el, para_count.val, style_headings))
        }
        "tbl" => {
          table_count.val += 1
          blocks.push(parse_docx_table(el, table_count.val))
        }
        "sdt" =>
          if el.child("sdtContent") is Some(content) {
            collect_docx_body_blocks(
              content, style_headings, blocks, para_count, table_count,
            )
          }
        _ => ()
      }
    }
  }
}

///|
priv enum DocxAnchor {
  ParaOrdinal(Int32)
  TableOrdinal(Int32, row~ : Int32?, col~ : Int32?)
  BlockOrdinal(Int32)
  HeadingText(String)
}

///|
fn parse_docx_anchor(raw : String) -> DocxAnchor? {
  let trimmed = raw.trim().to_owned()
  let heading_rest = match trimmed.strip_prefix("heading:") {
    Some(rest) => Some(rest)
    None => trimmed.strip_prefix("h:")
  }
  if heading_rest is Some(rest) {
    let h = rest.trim().to_owned()
    if !h.is_empty() {
      return Some(HeadingText(h))
    }
    return None
  }
  let stripped = match trimmed.strip_prefix("/docx/body/") {
    Some(rest) => rest.to_owned()
    None => trimmed
  }
  if parse_indexed_token(stripped, "p") is Some(n) {
    return Some(ParaOrdinal(n))
  }
  let block_n = match parse_indexed_token(stripped, "b") {
    Some(n) => Some(n)
    None => parse_indexed_token(stripped, "block")
  }
  if block_n is Some(n) {
    return Some(BlockOrdinal(n))
  }
  if stripped.has_prefix("t[") {
    let parts = stripped.split("/").map(p => p.to_owned()).collect()
    if parts.length() >= 1 && parse_indexed_token(parts[0], "t") is Some(t) {
      let mut row : Int32? = None
      let mut col : Int32? = None
      if parts.length() >= 2 && parse_indexed_token(parts[1], "r") is Some(r) {
        row = Some(r)
      }
      if parts.length() >= 3 && parse_indexed_token(parts[2], "c") is Some(c) {
        col = Some(c)
      }
      return Some(TableOrdinal(t, row~, col~))
    }
  }
  None
}

///|
fn resolve_docx_anchor_index(
  blocks : Array[DocxBlock],
  anchor : DocxAnchor,
) -> (Int32, Int32?, Int32?)? {
  match anchor {
    ParaOrdinal(target_p) => {
      for idx, block in blocks {
        if block is DocxPara(para_ordinal~, ..) && para_ordinal == target_p {
          return Some((idx, None, None))
        }
      }
      None
    }
    TableOrdinal(target_t, row~, col~) => {
      for idx, block in blocks {
        if block is DocxTbl(table_ordinal~, ..) && table_ordinal == target_t {
          return Some((idx, row, col))
        }
      }
      None
    }
    BlockOrdinal(b) => {
      let idx = b - 1
      if idx >= 0 && idx < blocks.length() {
        Some((idx, None, None))
      } else {
        None
      }
    }
    HeadingText(query) => {
      let wanted = normalize_ws(query)
      let wanted_lower = ascii_lower(wanted)
      // Prefer exact match on heading paragraphs.
      for idx, block in blocks {
        if block is DocxPara(heading_level=Some(_), ..) {
          let text = normalize_ws(block.plain_text())
          if text == wanted || ascii_lower(text) == wanted_lower {
            return Some((idx, None, None))
          }
        }
      }
      // Next: exact match on any paragraph.
      for idx, block in blocks {
        let text = normalize_ws(block.plain_text())
        if text == wanted || ascii_lower(text) == wanted_lower {
          return Some((idx, None, None))
        }
      }
      // Finally: substring match on heading paragraphs.
      for idx, block in blocks {
        if block is DocxPara(heading_level=Some(_), ..) {
          let text = ascii_lower(normalize_ws(block.plain_text()))
          if text.contains(wanted_lower) {
            return Some((idx, None, None))
          }
        }
      }
      None
    }
  }
}

///|
/// Extract a bounded AST-addressed partial excerpt from a DOCX binary package.
pub fn extract_docx(
  bytes : Bytes,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let zip = match open_zip_directory(bytes) {
    Ok(z) => z
    Err(msg) => return Err(msg)
  }
  let doc_xml = match zip.read_entry_text("word/document.xml") {
    Ok(Some(xml)) => xml
    Ok(None) => return Err("Missing word/document.xml")
    Err(msg) => return Err(msg)
  }
  let style_headings = match zip.read_entry_text("word/styles.xml") {
    Ok(Some(xml)) => parse_docx_style_headings(xml)
    _ => Map([])
  }
  guard parse_xml(doc_xml) is Some(doc_root) else {
    return Err("Malformed word/document.xml")
  }
  guard doc_root.child("body") is Some(body) else {
    return Err("Missing document body")
  }
  let blocks : Array[DocxBlock] = []
  let para_count = Ref(0)
  let table_count = Ref(0)
  collect_docx_body_blocks(
    body, style_headings, blocks, para_count, table_count,
  )
  guard !blocks.is_empty() else {
    return Err("Document contains no body blocks")
  }

  let ctx = excerpt.context.unwrap_or(1).clamp(min=0, max=4)
  let mut target_start = 0
  let mut target_end = 0
  let mut table_row_hl : Int32? = None
  let mut table_col_hl : Int32? = None
  let mut resolved_location = excerpt.location_label()

  match excerpt.start {
    Some(raw_start) => {
      guard parse_docx_anchor(raw_start) is Some(start_anchor) else {
        return Err("Unsupported Word location: \{raw_start}")
      }
      guard resolve_docx_anchor_index(blocks, start_anchor)
        is Some((idx, row_hl, col_hl)) else {
        return Err("Target location not found in document: \{raw_start}")
      }
      target_start = idx
      target_end = idx
      table_row_hl = row_hl
      table_col_hl = col_hl
      if excerpt.end is Some(raw_end) {
        if parse_docx_anchor(raw_end) is Some(end_anchor) &&
          resolve_docx_anchor_index(blocks, end_anchor) is Some((e_idx, _, _)) &&
          e_idx >= target_start {
          target_end = e_idx
        }
      } else if start_anchor is HeadingText(_) {
        // Heading anchor without explicit `end`: include up to 2 following
        // non-empty body blocks until the next heading.
        let mut included = 0
        let mut cursor = target_start + 1
        while cursor < blocks.length() && included < 2 {
          match blocks[cursor] {
            DocxPara(heading_level=Some(_), ..) => break
            block if !block.is_empty() => {
              target_end = cursor
              included += 1
            }
            _ => ()
          }
          cursor += 1
        }
      }
    }
    None => {
      // No explicit `start`: locate first block matching `focus`, else start at first non-empty block.
      let mut found_idx : Int32? = None
      if excerpt.focus is Some(spec) {
        for idx, block in blocks {
          if match_focus_span(block.plain_text(), spec) is Some(_) {
            found_idx = Some(idx)
            break
          }
        }
      }
      match found_idx {
        Some(idx) => {
          target_start = idx
          target_end = idx
          if blocks[idx] is DocxPara(para_ordinal~, ..) {
            resolved_location = Some("p[\{para_ordinal}]")
          }
        }
        None => {
          let mut first = 0
          while first < blocks.length() && blocks[first].is_empty() {
            first += 1
          }
          if first >= blocks.length() {
            first = 0
          }
          target_start = first
          target_end = if first + 2 < blocks.length() {
            first + 2
          } else {
            blocks.length() - 1
          }
        }
      }
    }
  }

  // Expand context skipping purely empty spacer paragraphs so context is meaningful.
  let mut win_start = target_start
  let mut before_count = 0
  let mut i = target_start - 1
  while i >= 0 && before_count < ctx {
    if !blocks[i].is_empty() {
      win_start = i
      before_count += 1
    }
    i -= 1
  }
  let mut win_end = target_end
  let mut after_count = 0
  let mut j = target_end + 1
  while j < blocks.length() && after_count < ctx {
    if !blocks[j].is_empty() {
      win_end = j
      after_count += 1
    }
    j += 1
  }

  // First pass: check whether `focus` matches anywhere inside the target blocks.
  let mut any_focus_matched = false
  if excerpt.focus is Some(spec) {
    for idx in target_start..<=target_end {
      if idx >= 0 &&
        idx < blocks.length() &&
        match_focus_span(blocks[idx].plain_text(), spec) is Some(_) {
        any_focus_matched = true
        break
      }
    }
  }

  let out_blocks : Array[ExcerptBlock] = []
  let mut total_chars = 0
  let mut truncated = false
  for idx in win_start..<=win_end {
    let block = blocks[idx]
    if block.is_empty() {
      continue
    }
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
    match block {
      DocxPara(heading_level~, bullet~, runs~, ..) => {
        let limit = if is_target { MaxParagraphChars } else { 220 }
        let (projected, matched, clipped) = apply_focus_to_runs(
          runs,
          active_focus,
          max_chars=limit,
        )
        if clipped {
          truncated = true
        }
        total_chars += flatten_runs_text(projected).length()
        match heading_level {
          Some(level) =>
            out_blocks.push(
              Heading(
                level~,
                runs=projected,
                target=is_target,
                has_focus=matched,
              ),
            )
          None =>
            out_blocks.push(
              Paragraph(
                runs=projected,
                bullet~,
                target=is_target,
                has_focus=matched,
              ),
            )
        }
      }
      DocxTbl(rows~, ..) => {
        guard !rows.is_empty() else { continue }
        let headers = rows[0]
        let body_rows = if rows.length() > 1 { rows[1:].to_owned() } else { [] }
        for row in rows {
          for cell in row {
            total_chars += cell.length()
          }
        }
        out_blocks.push(
          DocTable(
            headers~,
            rows=body_rows,
            target=is_target,
            target_row=if is_target { table_row_hl } else { None },
            target_col=if is_target { table_col_hl } else { None },
            has_focus=is_target && any_focus_matched,
            focus=active_focus,
          ),
        )
      }
    }
  }
  if truncated {
    out_blocks.push(Ellipsis("…"))
  }
  Ok(
    Document(
      blocks=out_blocks,
      resolved_location~,
      truncated~,
      focus_matched=any_focus_matched,
    ),
  )
}
