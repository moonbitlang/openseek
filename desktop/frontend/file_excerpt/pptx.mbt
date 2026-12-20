// PPTX AST partial excerpt extractor.
// Reads ONLY `ppt/presentation.xml`, `ppt/_rels/presentation.xml.rels`, and
// the SINGLE target slide XML `ppt/slides/slideX.xml`. Never unpacks other
// slides, slide masters, or embedded images.

///|
priv enum PptxShapeBlock {
  PptxText(is_title~ : Bool, paragraphs~ : Array[(String?, Array[InlineRun])])
  PptxTable(rows~ : Array[Array[String]])
}

///|
fn PptxShapeBlock::plain_text(self : PptxShapeBlock) -> String {
  match self {
    PptxText(paragraphs~, ..) =>
      paragraphs.iter().map(p => flatten_runs_text(p.1)).join("\n")
    PptxTable(rows~) => rows.iter().map(row => row.join(" ")).join("\n")
  }
}

///|
fn parse_presentation_slides(
  pres_xml : String,
  rels_xml : String,
) -> Array[String] {
  let rels = parse_rels_map(rels_xml)
  let slides : Array[String] = []
  guard parse_xml(pres_xml) is Some(root) &&
    root.child("sldIdLst") is Some(list) else {
    return slides
  }
  for sld in list.children_named("sldId") {
    if sld.attr("id") is Some(rid) {
      // `p:sldId` has both `id` (numeric) and `r:id` (relationship ID).
      // Prefer the explicit `r:id` attribute!
      let rel_id = match sld.attrs.get("r:id") {
        Some(v) => v
        None => rid
      }
      if rels.get(rel_id) is Some(target) {
        slides.push(resolve_opc_target("ppt", target))
      }
    }
  }
  slides
}

///|
fn parse_pptx_text_body(
  tx_body : XmlElement,
) -> Array[(String?, Array[InlineRun])] {
  let paragraphs : Array[(String?, Array[InlineRun])] = []
  for p in tx_body.children_named("p") {
    let runs : Array[InlineRun] = []
    let mut bullet : String? = None
    if p.child("pPr") is Some(ppr) {
      let has_no_bullet = ppr.child("buNone") is Some(_)
      if !has_no_bullet {
        if ppr.child("buChar") is Some(bu) && bu.attr("char") is Some(ch) {
          bullet = Some(ch)
        } else if ppr.child("buAutoNum") is Some(_) {
          bullet = Some("•")
        } else if ppr.attr("lvl") is Some(lvl) && lvl != "0" {
          bullet = Some("•")
        }
      }
    }
    for node in p.children {
      if node is Element(el) {
        match el.local_name() {
          "r" | "fld" => {
            let mut bold = false
            let mut italic = false
            let mut underline = false
            let mut strike = false
            if el.child("rPr") is Some(rpr) {
              bold = rpr.attr("b") == Some("1") || rpr.attr("b") == Some("true")
              italic = rpr.attr("i") == Some("1") ||
                rpr.attr("i") == Some("true")
              underline = rpr.attr("u") is Some(u) && u != "none"
              strike = rpr.attr("strike") is Some(s) && s != "noStrike"
            }
            let text = el.child("t").map(t => t.text_content()).unwrap_or("")
            if !text.is_empty() {
              runs.push({
                text,
                bold,
                italic,
                underline,
                strike,
                code: false,
                highlight: false,
                syntax_class: None,
              })
            }
          }
          "br" => runs.push(InlineRun::plain("\n"))
          _ => ()
        }
      }
    }
    let text = normalize_ws(flatten_runs_text(runs))
    if !text.is_empty() {
      paragraphs.push((bullet, runs))
    }
  }
  paragraphs
}

///|
fn parse_pptx_table(tbl : XmlElement) -> PptxShapeBlock? {
  let rows : Array[Array[String]] = []
  for tr in tbl.children_named("tr") {
    if rows.length() >= MaxSheetRows {
      break
    }
    let cells : Array[String] = []
    for tc in tr.children_named("tc") {
      if cells.length() >= MaxSheetCols {
        break
      }
      let text = match tc.child("txBody") {
        Some(tx) =>
          parse_pptx_text_body(tx)
          .iter()
          .map(p => normalize_ws(flatten_runs_text(p.1)))
          .join(" ")
        None => ""
      }
      cells.push(text)
    }
    if !cells.is_empty() {
      rows.push(cells)
    }
  }
  if rows.is_empty() {
    None
  } else {
    Some(PptxTable(rows~))
  }
}

///|
fn collect_pptx_shapes(
  container : XmlElement,
  out : Array[PptxShapeBlock],
) -> Unit {
  for node in container.children {
    guard node is Element(el) else { continue }
    match el.local_name() {
      "sp" => {
        guard el.child("txBody") is Some(tx) else { continue }
        let paragraphs = parse_pptx_text_body(tx)
        if paragraphs.is_empty() {
          continue
        }
        let mut is_title = false
        if el.child("nvSpPr") is Some(nv) &&
          nv.child("nvPr") is Some(nv_pr) &&
          nv_pr.child("ph") is Some(ph) &&
          ph.attr("type") is Some(t) {
          is_title = t is ("title" | "ctrTitle" | "subTitle")
        }
        out.push(PptxText(is_title~, paragraphs~))
      }
      "graphicFrame" =>
        // Locate embedded `<a:tbl>` inside `<a:graphic><a:graphicData>`.
        if el.child("graphic") is Some(g) &&
          g.child("graphicData") is Some(gd) &&
          gd.child("tbl") is Some(tbl) {
          if parse_pptx_table(tbl) is Some(block) {
            out.push(block)
          }
        }
      "grpSp" => collect_pptx_shapes(el, out)
      _ => ()
    }
  }
}

///|
fn parse_pptx_target(
  start : String?,
  end : String?,
) -> (Int32, Int32?, Int32?)? {
  guard start is Some(raw) else { return Some((1, None, None)) }
  let trimmed = raw.trim().to_owned()
  let (slide_part, shape_part) = match trimmed.split_once("/") {
    Some((a, b)) => (a.trim().to_owned(), Some(b.trim().to_owned()))
    None => (trimmed, None)
  }
  let slide = if parse_indexed_token(slide_part, "slide") is Some(n) {
    n
  } else if parse_indexed_token(slide_part, "s") is Some(n) {
    n
  } else if slide_part.strip_prefix("slide:") is Some(rest) &&
    parse_pos_int(rest) is Some(n) {
    n
  } else if slide_part.strip_prefix("slide=") is Some(rest) &&
    parse_pos_int(rest) is Some(n) {
    n
  } else {
    return None
  }
  let parse_shape = (text : String) => {
    let tail = match text.split_once("/") {
      Some((_, b)) => b.trim().to_owned()
      None => text.trim().to_owned()
    }
    if parse_indexed_token(tail, "shape") is Some(n) {
      Some(n)
    } else if parse_indexed_token(tail, "p") is Some(n) {
      Some(n)
    } else if parse_indexed_token(tail, "b") is Some(n) {
      Some(n)
    } else {
      None
    }
  }
  let start_shape = shape_part.bind(parse_shape)
  let end_shape = end.bind(parse_shape)
  Some((slide, start_shape, end_shape))
}

///|
/// Extract a bounded single-slide / shape-level AST excerpt from a PPTX package.
pub fn extract_pptx(
  bytes : Bytes,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let zip = match open_zip_directory(bytes) {
    Ok(z) => z
    Err(msg) => return Err(msg)
  }
  let pres_xml = match zip.read_entry_text("ppt/presentation.xml") {
    Ok(Some(xml)) => xml
    Ok(None) => return Err("Missing ppt/presentation.xml")
    Err(msg) => return Err(msg)
  }
  let rels_xml = match zip.read_entry_text("ppt/_rels/presentation.xml.rels") {
    Ok(Some(xml)) => xml
    Ok(None) => return Err("Missing ppt/_rels/presentation.xml.rels")
    Err(msg) => return Err(msg)
  }
  let slides = parse_presentation_slides(pres_xml, rels_xml)
  guard !slides.is_empty() else {
    return Err("Presentation contains no slides")
  }
  guard parse_pptx_target(excerpt.start, excerpt.end)
    is Some((slide_num, start_shape, end_shape)) else {
    return Err(
      "Unsupported PowerPoint location: \{excerpt.start.unwrap_or("")}",
    )
  }
  guard slide_num >= 1 && slide_num <= slides.length() else {
    return Err("Slide \{slide_num} out of range (1..\{slides.length()})")
  }
  let slide_path = slides[slide_num - 1]
  let slide_xml = match zip.read_entry_text(slide_path) {
    Ok(Some(xml)) => xml
    Ok(None) => return Err("Missing slide XML: \{slide_path}")
    Err(msg) => return Err(msg)
  }
  guard parse_xml(slide_xml) is Some(root) &&
    root.child("cSld") is Some(csld) &&
    csld.child("spTree") is Some(sp_tree) else {
    return Err("Malformed slide XML")
  }
  let shapes : Array[PptxShapeBlock] = []
  collect_pptx_shapes(sp_tree, shapes)
  guard !shapes.is_empty() else {
    return Err("Slide \{slide_num} has no extractable text shapes")
  }

  let ctx = excerpt.context.unwrap_or(1).clamp(min=0, max=4)
  let (target_start, target_end) = match start_shape {
    Some(s) => {
      let s_idx = (s - 1).clamp(min=0, max=shapes.length() - 1)
      let e_idx = match end_shape {
        Some(e) if e >= s => (e - 1).clamp(min=s_idx, max=shapes.length() - 1)
        _ => s_idx
      }
      (s_idx, e_idx)
    }
    None => (0, shapes.length() - 1)
  }
  let win_start = if target_start > ctx { target_start - ctx } else { 0 }
  let win_end = if target_end + ctx < shapes.length() {
    target_end + ctx
  } else {
    shapes.length() - 1
  }

  let mut any_focus_matched = false
  if excerpt.focus is Some(spec) {
    for idx in target_start..<=target_end {
      if match_focus_span(shapes[idx].plain_text(), spec) is Some(_) {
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
    // When showing a whole slide without explicit shape selector and without
    // focus, render cleanly without highlighting every single shape in amber.
    let highlight_block = match (start_shape, any_focus_matched) {
      (Some(_), _) => is_target
      (None, true) => is_target
      (None, false) => false
    }
    let active_focus = if is_target && any_focus_matched {
      excerpt.focus
    } else {
      None
    }
    match shapes[idx] {
      PptxText(is_title~, paragraphs~) =>
        for p_idx, pair in paragraphs {
          if out_blocks.length() >= MaxExcerptBlocks ||
            total_chars >= MaxDocumentChars {
            truncated = true
            break
          }
          let (bullet, runs) = pair
          let (projected, matched, clipped) = apply_focus_to_runs(
            runs,
            active_focus,
            max_chars=MaxParagraphChars,
          )
          if clipped {
            truncated = true
          }
          total_chars += flatten_runs_text(projected).length()
          let para_target = if start_shape is None && any_focus_matched {
            matched
          } else {
            highlight_block
          }
          if is_title && p_idx == 0 {
            out_blocks.push(
              Heading(
                level=3,
                runs=projected,
                target=para_target,
                has_focus=matched,
              ),
            )
          } else {
            out_blocks.push(
              Paragraph(
                runs=projected,
                bullet~,
                target=para_target,
                has_focus=matched,
              ),
            )
          }
        }
      PptxTable(rows~) => {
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
            target=highlight_block,
            target_row=None,
            target_col=None,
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
  let loc = match (start_shape, end_shape) {
    (Some(s), Some(e)) if e > s =>
      "Slide \{slide_num}/\{slides.length()} · shape[\{s}]–shape[\{e}]"
    (Some(s), _) => "Slide \{slide_num}/\{slides.length()} · shape[\{s}]"
    _ => "Slide \{slide_num}/\{slides.length()}"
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
