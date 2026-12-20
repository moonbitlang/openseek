// Partial AST extractors for Office documents (DOCX, XLSX, PPTX) built
// directly on `office.mbt` (`moonbitlang/docx2html`, `moonbitlang/mbtexcel`,
// and `moonbitlang/docx2html/xml`) with zero hand-rolled XML/OOXML parsers.

///|
// ---- DOCX (reuses `@docx2html.read_docx` + `@docx_inspect.heading_level`) ----

///|
fn docx_heading_level(props : @docx_doc.ParagraphProperties) -> Int32? {
  match @docx_inspect.heading_level(props) {
    Some(lvl) => Some(lvl)
    None => {
      let check = (raw : String) => {
        let low = raw.trim().to_owned().to_lower()
        if low == "title" || low == "标题" {
          Some(1)
        } else {
          None
        }
      }
      match props.style_name.bind(check) {
        Some(lvl) => Some(lvl)
        None => props.style_id.bind(check)
      }
    }
  }
}

///|
fn collect_docx_runs(
  nodes : Array[@docx_doc.DocumentElement],
  bold~ : Bool = false,
  italic~ : Bool = false,
  underline~ : Bool = false,
  strike~ : Bool = false,
  out : Array[InlineRun],
) -> Unit {
  for node in nodes {
    match node {
      Text(t) =>
        if !t.is_empty() {
          out.push({
            text: t,
            bold,
            italic,
            underline,
            strike,
            code: false,
            syntax_class: None,
            highlight: false,
          })
        }
      Tab => out.push(InlineRun::plain(" "))
      Break(_) => out.push(InlineRun::plain(" "))
      Run(children~, properties~) =>
        collect_docx_runs(
          children,
          bold=bold || properties.is_bold,
          italic=italic || properties.is_italic,
          underline=underline || properties.is_underline,
          strike=strike || properties.is_strikethrough,
          out,
        )
      Hyperlink(children~, ..) =>
        collect_docx_runs(children, bold~, italic~, underline~, strike~, out)
      Field(result~, ..) =>
        if !result.is_empty() {
          out.push(InlineRun::plain(result))
        }
      _ => ()
    }
  }
}

///|
fn docx_cell_text(cell : @docx_doc.DocumentElement) -> String {
  match cell {
    TableCell(children~, ..) =>
      children
      .iter()
      .map(ch => normalize_ws(ch.to_raw_text()))
      .filter(s => !s.is_empty())
      .collect()
      .join(" ")
    _ => ""
  }
}

///|
/// Extract a bounded partial excerpt from a `.docx` package using `@docx2html`.
pub fn extract_docx(
  bytes : Bytes,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let doc = @docx2html.read_docx(bytes.exact_view()) catch {
    _ => return Err("Invalid DOCX package")
  }
  guard doc is Document(children~, ..) else { return Err("Invalid DOCX body") }
  let blocks : Array[RawDocBlock] = []
  let para_idx : Map[Int32, Int32] = Map([])
  let table_idx : Map[Int32, Int32] = Map([])
  let headings : Array[(Int32, Int32, String)] = []
  let mut p_ord = 0
  let mut t_ord = 0
  for child in children {
    match child {
      Paragraph(children=inlines, properties~) => {
        p_ord += 1
        let runs : Array[InlineRun] = []
        collect_docx_runs(inlines, runs)
        let plain = normalize_ws(flatten_runs(runs))
        if plain.is_empty() {
          continue
        }
        let idx = blocks.length()
        para_idx[p_ord] = idx
        match docx_heading_level(properties) {
          Some(level) => {
            headings.push((idx, level, plain))
            blocks.push(RawHeading(level~, runs~))
          }
          None => {
            let bullet = match properties.numbering {
              Some({ is_ordered: true, .. }) => Some("•")
              Some(_) => Some("•")
              None => None
            }
            blocks.push(RawParagraph(runs~, bullet~))
          }
        }
      }
      Table(children=trows, ..) => {
        t_ord += 1
        let headers : Array[String] = []
        let rows : Array[Array[String]] = []
        for r_i, row in trows {
          guard row is TableRow(children=cells, ..) else { continue }
          let row_vals = cells.map(docx_cell_text)
          if r_i == 0 {
            for v in row_vals {
              headers.push(v)
            }
          } else {
            rows.push(row_vals)
          }
        }
        if !headers.is_empty() || !rows.is_empty() {
          table_idx[t_ord] = blocks.length()
          blocks.push(RawTable(headers~, rows~))
        }
      }
      _ => ()
    }
  }
  guard !blocks.is_empty() else {
    return Err("Document has no readable blocks")
  }
  let mut t_start = 0
  let mut t_end = 0
  let mut t_row : Int32? = None
  let mut t_col : Int32? = None
  match excerpt.anchor() {
    Some(DocxParagraph(start~, end~)) => {
      guard para_idx.get(start) is Some(s) else {
        return Err("Paragraph p[\{start}] not found")
      }
      t_start = s
      t_end = para_idx.get(end).unwrap_or(s).max(s)
    }
    Some(DocxTable(table~, row~, col~)) => {
      guard table_idx.get(table) is Some(s) else {
        return Err("Table t[\{table}] not found")
      }
      t_start = s
      t_end = s
      t_row = row
      t_col = col
    }
    Some(BlockRange(start~, end~)) => {
      t_start = (start - 1).clamp(min=0, max=blocks.length() - 1)
      t_end = (end - 1).clamp(min=t_start, max=blocks.length() - 1)
    }
    Some(Heading(query)) => {
      let q = normalize_ws(query).to_lower()
      let mut hit : (Int32, Int32)? = None
      for h in headings {
        if normalize_ws(h.2).to_lower() == q {
          hit = Some((h.0, h.1))
          break
        }
      }
      if hit is None {
        for h in headings {
          if normalize_ws(h.2).to_lower().contains(q) {
            hit = Some((h.0, h.1))
            break
          }
        }
      }
      guard hit is Some((h_idx, h_lvl)) else {
        return Err("Heading \"\{query}\" not found")
      }
      t_start = h_idx
      let mut sec_end = h_idx
      for i in (h_idx + 1)..<blocks.length() {
        if blocks[i] is RawHeading(level~, ..) && level <= h_lvl {
          break
        }
        sec_end = i
        if sec_end - h_idx >= 5 {
          break
        }
      }
      t_end = sec_end
    }
    _ => t_end = (blocks.length() - 1).min(2)
  }
  let ctx = excerpt.context.unwrap_or(1).clamp(min=0, max=4)
  Ok(
    slice_doc_blocks(
      blocks,
      t_start,
      t_end,
      ctx,
      excerpt.focus,
      resolved_location=excerpt.location_label(),
      table_row=t_row,
      table_col=t_col,
    ),
  )
}

///|
// ---- XLSX (reuses `@mbtexcel.read` + `Workbook::get_cell_value_rc`) ----

///|
fn format_numeric_display(raw : String) -> String {
  let trimmed = raw.trim().to_owned()
  guard trimmed.split_once(".") is Some((_, frac)) &&
    frac.length() > 6 &&
    !frac.contains("e") &&
    !frac.contains("E") else {
    return trimmed
  }
  let parsed = @string.parse_double(trimmed) catch { _ => return trimmed }
  let rounded = (parsed * 10000.0).round() / 10000.0
  let s = rounded.to_string()
  if s.contains(".") {
    let mut end = s.length()
    while end > 0 && s.code_unit_at(end - 1) == '0' {
      end -= 1
    }
    if end > 0 && s.code_unit_at(end - 1) == '.' {
      end -= 1
    }
    slice_utf16(s, 0, end)
  } else {
    s
  }
}

///|
fn looks_numeric(text : String) -> Bool {
  let t = text.trim().to_owned()
  guard !t.is_empty() else { return false }
  let mut digits = 0
  for ch in t {
    if ch >= '0' && ch <= '9' {
      digits += 1
    } else if !(ch is ('-' | '+' | '.' | ',' | '%' | '$' | '¥' | '€' | ' ')) {
      return false
    }
  }
  digits > 0
}

///|
/// Extract a bounded sheet slice from an `.xlsx` workbook using `@mbtexcel`.
pub fn extract_xlsx(
  bytes : Bytes,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let limits = @xlsx.ReadLimits::with_values(
    max_package_bytes=20 * 1024 * 1024,
    max_entry_uncompressed_bytes=16 * 1024 * 1024,
    max_total_uncompressed_bytes=48 * 1024 * 1024,
    max_materialized_cells=250_000,
  ) catch {
    _ => return Err("Invalid XLSX limits")
  }
  let wb = @mbtexcel.read(bytes.exact_view(), limits~) catch {
    _ => return Err("Invalid XLSX package")
  }
  let sheet_names = wb.get_sheet_list()
  guard !sheet_names.is_empty() else {
    return Err("Workbook contains no sheets")
  }
  let (req_sheet, r1, c1, r2, c2) = match excerpt.anchor() {
    Some(SheetRange(sheet~, r1~, c1~, r2~, c2~, ..)) => (sheet, r1, c1, r2, c2)
    _ => (None, 1, 1, 6, 6)
  }
  let sheet_name = match req_sheet {
    Some(want) => {
      let mut found : String? = None
      for name in sheet_names {
        if name == want {
          found = Some(name)
          break
        }
      }
      if found is None {
        let low = want.to_lower()
        for name in sheet_names {
          if name.to_lower() == low {
            found = Some(name)
            break
          }
        }
      }
      guard found is Some(name) else {
        return Err("Worksheet \"\{want}\" not found")
      }
      name
    }
    None => sheet_names[0]
  }
  let (max_r, max_c) = match wb.sheet(sheet_name) {
    Some(ws) => (ws.max_row().max(r2), ws.max_col().max(c2))
    None => (r2, c2)
  }
  let ctx = excerpt.context.unwrap_or(1).clamp(min=0, max=4)
  let col_lo = (c1 - ctx).max(1)
  let col_hi = (c2 + ctx).min(max_c).min(col_lo + MaxSheetCols - 1)
  let mut row_lo = (r1 - ctx).max(1)
  let mut row_hi = (r2 + ctx).min(max_r).min(row_lo + MaxSheetRows - 1)
  let row_has_value = (r : Int32) => {
    for c in col_lo..<=col_hi {
      let v = wb.get_cell_value_rc(sheet_name, r, c) catch { _ => None }
      if v is Some(s) && !s.trim().is_empty() {
        return true
      }
    }
    false
  }
  while row_lo < r1 && !row_has_value(row_lo) {
    row_lo += 1
  }
  while row_hi > r2 && !row_has_value(row_hi) {
    row_hi -= 1
  }
  let include_header = row_lo > 1 && row_has_value(1)
  let row_nums : Array[Int32] = []
  if include_header {
    row_nums.push(1)
  }
  for r in row_lo..<=row_hi {
    row_nums.push(r)
  }
  let col_headers : Array[String] = []
  for c in col_lo..<=col_hi {
    let label = @mbtexcel.column_number_to_name(c) catch { _ => c.to_string() }
    col_headers.push(label)
  }
  let mut any_focus = false
  let rows : Array[SheetRow] = []
  for idx, r in row_nums {
    let cells : Array[SheetCell] = []
    for c in col_lo..<=col_hi {
      let raw_val = (wb.get_cell_value_rc(sheet_name, r, c) catch { _ => None }).unwrap_or(
        "",
      )
      let numeric = looks_numeric(raw_val)
      let display = if numeric {
        format_numeric_display(raw_val)
      } else {
        raw_val
      }
      let is_target = r >= r1 && r <= r2 && c >= c1 && c <= c2
      let (runs, matched, _) = apply_focus_to_text(
        display,
        if is_target {
          excerpt.focus
        } else {
          None
        },
        max_chars=120,
      )
      if matched {
        any_focus = true
      }
      cells.push({
        col: c,
        runs,
        target: is_target,
        has_focus: matched,
        numeric,
      })
    }
    rows.push({
      row_number: r,
      is_header: r == 1 || (idx == 0 && r == row_lo && row_lo < r1),
      cells,
      ellipsis_before: idx == 1 && include_header && row_lo > 2,
    })
  }
  let start_name = (@mbtexcel.column_number_to_name(c1) catch { _ => "A" }) +
    r1.to_string()
  let end_name = (@mbtexcel.column_number_to_name(c2) catch { _ => "A" }) +
    r2.to_string()
  let range_str = if start_name == end_name {
    start_name
  } else {
    "\{start_name}:\{end_name}"
  }
  Ok(
    Sheet(
      sheet_name=Some(sheet_name),
      col_headers~,
      rows~,
      resolved_location=Some("\{sheet_name}!\{range_str}"),
      truncated=r2 - r1 + 1 > MaxSheetRows || c2 - c1 + 1 > MaxSheetCols,
      focus_matched=any_focus,
    ),
  )
}

///|
// ---- PPTX (single-slide ZIP entry + `@docx_xml.read_xml_string`) ----

///|
const MaxZipEntryBytes : UInt64 = 8UL * 1024UL * 1024UL

///|
fn slice_zip_range(bytes : Bytes, range : @zip.ReadRange) -> BytesView? {
  let len = range.length()
  let off = range.offset()
  let total = bytes.length().to_uint64()
  if len < 0 || off > total || off + len.to_uint64() > total {
    return None
  }
  Some(bytes[off.to_int():off.to_int() + len])
}

///|
fn zip_read_text(bytes : Bytes, target : String) -> String? {
  let clean = target
    .strip_prefix("/")
    .unwrap_or(target.clamped_view())
    .to_owned()
    .to_lower()
  let dir_reader = @zip.DirectoryReader(
    bytes.length().to_uint64(),
    limits=@zip.DirectoryLimits(
      max_directory_bytes=4UL * 1024UL * 1024UL,
      max_entries=8192UL,
    ),
  )
  let dir = try {
    for input = (b"" : BytesView) {
      match dir_reader.advance(input) {
        NeedRead(range) =>
          match slice_zip_range(bytes, range) {
            Some(chunk) => continue chunk
            None => return None
          }
        Done(directory) => break directory
      }
    }
  } catch {
    _ => return None
  }
  for idx, entry in dir.entries() {
    let name = entry
      .name()
      .strip_prefix("/")
      .unwrap_or(entry.name().clamped_view())
      .to_owned()
      .to_lower()
    if entry.is_directory() || name != clean {
      continue
    }
    if entry.uncompressed_size() > MaxZipEntryBytes {
      return None
    }
    let reader = dir.open_entry(
      idx,
      limits=@zip.EntryReadLimits(max_output_bytes=MaxZipEntryBytes),
    ) catch {
      _ => return None
    }
    let storage = FixedArray::make(8192, b'\x00')
    let out_view = storage.mut_view(start=0, end=8192)
    let decoded : Array[Byte] = []
    let ok = try {
      for input = (b"" : BytesView) {
        let status = reader.step(input, out_view)
        let produced = reader.last_produced()
        for i in 0..<produced {
          decoded.push(out_view[i])
        }
        match status {
          NeedRead(range) =>
            match slice_zip_range(bytes, range) {
              Some(chunk) => continue chunk
              None => break false
            }
          NeedMoreOutput => continue (b"" : BytesView)
          Done => break true
        }
      }
    } catch {
      _ => false
    }
    guard ok else { return None }
    let text = @utf8.decode(Bytes::from_array(decoded).exact_view()) catch {
      _ => return None
    }
    return Some(text)
  }
  None
}

///|
fn xml_local(name : String) -> String {
  let s = match name.rev_split_once("}") {
    Some((_, r)) => r.to_owned()
    None => name
  }
  match s.rev_split_once(":") {
    Some((_, r)) => r.to_owned()
    None => s
  }
}

///|
fn xml_attr(elem : @docx_xml.XmlElement, key : String) -> String? {
  match elem.attributes.get(key) {
    Some(v) => Some(v)
    None => {
      for k, v in elem.attributes {
        if xml_local(k) == key {
          return Some(v)
        }
      }
      None
    }
  }
}

///|
fn xml_all(
  root : @docx_xml.XmlElement,
  tag : String,
) -> Array[@docx_xml.XmlElement] {
  let out : Array[@docx_xml.XmlElement] = []
  fn walk(node : @docx_xml.XmlElement, depth : Int32) {
    if depth >= 64 {
      return
    }
    for ch in node.children {
      if ch is @docx_xml.XmlElement(e) {
        if xml_local(e.name) == tag {
          out.push(e)
        }
        walk(e, depth + 1)
      }
    }
  }
  walk(root, 0)
  out
}

///|
fn pptx_slide_parts(bytes : Bytes) -> Array[String] {
  guard zip_read_text(bytes, "ppt/presentation.xml") is Some(pres_xml) &&
    zip_read_text(bytes, "ppt/_rels/presentation.xml.rels") is Some(rels_xml) else {
    return []
  }
  let pres = @docx_xml.read_xml_string(pres_xml) catch { _ => return [] }
  let rels = @docx_xml.read_xml_string(rels_xml) catch { _ => return [] }
  let targets : Map[String, String] = Map([])
  for rel in xml_all(rels, "Relationship") {
    if xml_attr(rel, "Id") is Some(id) && xml_attr(rel, "Target") is Some(tgt) {
      let clean = tgt.strip_prefix("/").unwrap_or(tgt.clamped_view()).to_owned()
      targets[id] = if clean.has_prefix("ppt/") {
        clean
      } else {
        "ppt/\{clean}"
      }
    }
  }
  let slides : Array[String] = []
  for sld_id in xml_all(pres, "sldId") {
    let mut rid : String? = None
    for k, v in sld_id.attributes {
      if k == "r:id" || k.has_suffix("}id") {
        rid = Some(v)
        break
      }
    }
    if rid is Some(r) && targets.get(r) is Some(part) {
      slides.push(part)
    }
  }
  slides
}

///|
fn pptx_shape_runs(p : @docx_xml.XmlElement) -> Array[InlineRun] {
  let runs : Array[InlineRun] = []
  for ch in p.children {
    guard ch is @docx_xml.XmlElement(elem) else { continue }
    let tag = xml_local(elem.name)
    if tag == "r" {
      let mut bold = false
      let mut italic = false
      for rpr in xml_all(elem, "rPr") {
        bold = bold || xml_attr(rpr, "b") == Some("1")
        italic = italic || xml_attr(rpr, "i") == Some("1")
      }
      let buf = StringBuilder()
      for t in xml_all(elem, "t") {
        let s = t.text() catch { _ => "" }
        buf.write_string(s)
      }
      let txt = buf.to_string()
      if !txt.is_empty() {
        runs.push({
          text: txt,
          bold,
          italic,
          underline: false,
          strike: false,
          code: false,
          syntax_class: None,
          highlight: false,
        })
      }
    } else if tag == "br" {
      runs.push(InlineRun::plain(" "))
    }
  }
  runs
}

///|
/// Extract a bounded single-slide excerpt from a `.pptx` deck, decompressing
/// only `presentation.xml`, its `.rels`, and the single requested slide XML.
pub fn extract_pptx(
  bytes : Bytes,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let slides = pptx_slide_parts(bytes)
  guard !slides.is_empty() else {
    return Err("Presentation contains no slides")
  }
  let (slide_num, shape_start, shape_end) = match excerpt.anchor() {
    Some(Slide(slide~, shape_start~, shape_end~)) =>
      (slide, shape_start, shape_end)
    _ => (1, None, None)
  }
  guard slide_num >= 1 && slide_num <= slides.length() else {
    return Err("Slide \{slide_num} out of range (1..\{slides.length()})")
  }
  guard zip_read_text(bytes, slides[slide_num - 1]) is Some(slide_xml) else {
    return Err("Could not read slide \{slide_num}")
  }
  let root = @docx_xml.read_xml_string(slide_xml) catch {
    _ => return Err("Invalid slide XML")
  }
  let blocks : Array[RawDocBlock] = []
  let shape_ranges : Array[(Int32, Int32)] = []
  for sp in xml_all(root, "sp") {
    let mut is_title = false
    let mut skip = false
    for ph in xml_all(sp, "ph") {
      match xml_attr(ph, "type") {
        Some("title" | "ctrTitle") => is_title = true
        Some("sldNum" | "ftr" | "dt") => skip = true
        _ => ()
      }
    }
    if skip {
      continue
    }
    let first_idx = blocks.length()
    for p in xml_all(sp, "p") {
      let runs = pptx_shape_runs(p)
      if normalize_ws(flatten_runs(runs)).is_empty() {
        continue
      }
      if is_title && blocks.length() == first_idx {
        blocks.push(RawHeading(level=2, runs~))
      } else {
        blocks.push(RawParagraph(runs~, bullet=None))
      }
    }
    if blocks.length() > first_idx {
      shape_ranges.push((first_idx, blocks.length() - 1))
    }
  }
  guard !blocks.is_empty() else {
    return Err("Slide \{slide_num} contains no text")
  }
  let (ts, te) = match shape_start {
    Some(s) => {
      let si = (s - 1).clamp(min=0, max=shape_ranges.length() - 1)
      let ei = match shape_end {
        Some(e) if e >= s =>
          (e - 1).clamp(min=si, max=shape_ranges.length() - 1)
        _ => si
      }
      (shape_ranges[si].0, shape_ranges[ei].1)
    }
    None => (0, blocks.length() - 1)
  }
  let loc = match (shape_start, shape_end) {
    (Some(s), Some(e)) if e > s =>
      "Slide \{slide_num}/\{slides.length()} · shape[\{s}]–[\{e}]"
    (Some(s), _) => "Slide \{slide_num}/\{slides.length()} · shape[\{s}]"
    _ => "Slide \{slide_num}/\{slides.length()}"
  }
  let ctx = excerpt.context.unwrap_or(1).clamp(min=0, max=4)
  Ok(
    slice_doc_blocks(
      blocks,
      ts,
      te,
      ctx,
      excerpt.focus,
      resolved_location=Some(loc),
      plain_when_unfocused=shape_start is None,
    ),
  )
}
