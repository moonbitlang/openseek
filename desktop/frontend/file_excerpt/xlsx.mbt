// XLSX AST partial excerpt extractor.
// Reads ONLY `xl/workbook.xml`, `xl/_rels/workbook.xml.rels`, optional
// `xl/sharedStrings.xml`, and the SINGLE target `xl/worksheets/sheetN.xml`.
// Never parses other sheets or allocates dense arrays for sparse huge sheets.

///|
priv struct WorkbookSheet {
  name : String
  path : String
}

///|
fn parse_workbook_sheets(
  workbook_xml : String,
  rels_xml : String,
) -> Array[WorkbookSheet] {
  let rels = parse_rels_map(rels_xml)
  let sheets : Array[WorkbookSheet] = []
  guard parse_xml(workbook_xml) is Some(root) &&
    root.child("sheets") is Some(sheets_el) else {
    return sheets
  }
  for sheet in sheets_el.children_named("sheet") {
    guard sheet.attr("name") is Some(name) && sheet.attr("id") is Some(rid) else {
      continue
    }
    if rels.get(rid) is Some(target) {
      sheets.push({ name, path: resolve_opc_target("xl", target), })
    }
  }
  sheets
}

///|
fn parse_shared_strings(xml : String) -> Array[String] {
  let out : Array[String] = []
  guard parse_xml(xml) is Some(root) else { return out }
  for si in root.children_named("si") {
    let buf = StringBuilder()
    for node in si.children {
      if node is Element(el) {
        match el.local_name() {
          "t" => buf.write_string(el.text_content())
          "r" =>
            if el.child("t") is Some(t) {
              buf.write_string(t.text_content())
            }
          _ => ()
        }
      }
    }
    out.push(buf.to_string())
  }
  out
}

///|
fn unquote_sheet_name(raw : StringView) -> String {
  let trimmed = raw.trim()
  if trimmed.strip_prefix("'") is Some(rest) &&
    rest.strip_suffix("'") is Some(inner) {
    inner.to_owned().replace_all(old="''", new="'")
  } else {
    trimmed.to_owned()
  }
}

///|
fn parse_xlsx_target(
  start : String?,
  end : String?,
) -> (String?, Int32, Int32, Int32, Int32)? {
  guard start is Some(raw_start) else { return Some((None, 1, 1, 6, 6)) }
  let trimmed = raw_start.trim().to_owned()
  let (sheet_name, range_text) : (String?, String) = if trimmed.has_prefix(
      "sheet=",
    ) &&
    trimmed.contains("&range=") {
    match trimmed.strip_prefix("sheet=") {
      Some(rest) =>
        match rest.split_once("&range=") {
          Some((s, r)) => (Some(s.trim().to_owned()), r.trim().to_owned())
          None => return None
        }
      None => return None
    }
  } else {
    match trimmed.rev_split_once("!") {
      Some((s, r)) => (Some(unquote_sheet_name(s)), r.trim().to_owned())
      None => (None, trimmed)
    }
  }
  let (r1, c1, r2_init, c2_init) = match range_text.split_once(":") {
    Some((left, right)) => {
      guard parse_excel_cell(left) is Some((ar, ac)) &&
        parse_excel_cell(right) is Some((br, bc)) else {
        return None
      }
      (
        if ar <= br {
          ar
        } else {
          br
        },
        if ac <= bc {
          ac
        } else {
          bc
        },
        if ar <= br {
          br
        } else {
          ar
        },
        if ac <= bc {
          bc
        } else {
          ac
        },
      )
    }
    None => {
      guard parse_excel_cell(range_text) is Some((r, c)) else { return None }
      (r, c, r, c)
    }
  }
  let (r2, c2) = match end {
    Some(raw_end) => {
      let end_cell_text = match raw_end.rev_split_once("!") {
        Some((_, right)) => right.trim().to_owned()
        None => raw_end.trim().to_owned()
      }
      match parse_excel_cell(end_cell_text) {
        Some((er, ec)) =>
          (
            if er > r2_init {
              er
            } else {
              r2_init
            },
            if ec > c2_init {
              ec
            } else {
              c2_init
            },
          )
        None => (r2_init, c2_init)
      }
    }
    None => (r2_init, c2_init)
  }
  Some((sheet_name, r1, c1, r2, c2))
}

///|
fn extract_inline_str(cell_el : XmlElement) -> String {
  guard cell_el.child("is") is Some(is_el) else { return "" }
  let buf = StringBuilder()
  for node in is_el.children {
    if node is Element(el) {
      match el.local_name() {
        "t" => buf.write_string(el.text_content())
        "r" =>
          if el.child("t") is Some(t) {
            buf.write_string(t.text_content())
          }
        _ => ()
      }
    }
  }
  buf.to_string()
}

///|
fn format_xlsx_numeric(raw : String) -> String {
  let trimmed = raw.trim().to_owned()
  guard !trimmed.is_empty() else { return "" }
  if !trimmed.contains(".") || trimmed.contains("e") || trimmed.contains("E") {
    return trimmed
  }
  guard trimmed.split_once(".") is Some((_, frac)) && frac.length() > 6 else {
    return trimmed
  }
  let parsed = @string.parse_double(trimmed) catch { _ => return trimmed }
  if parsed.is_nan() || parsed.is_inf() {
    return trimmed
  }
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
    s.exact_view(end~).to_owned()
  } else {
    s
  }
}

///|
fn format_xlsx_cell_value(
  cell_el : XmlElement,
  shared : Array[String],
) -> (String, Bool) {
  let cell_type = cell_el.attr("t").unwrap_or("")
  match cell_type {
    "s" => {
      let raw = cell_el.child("v").map(v => v.text_content()).unwrap_or("")
      let idx = @string.parse_int(raw.trim(), radix=10) catch { _ => -1 }
      if idx >= 0 && idx < shared.length() {
        (shared[idx], false)
      } else {
        ("", false)
      }
    }
    "inlineStr" => (extract_inline_str(cell_el), false)
    "str" | "e" =>
      (cell_el.child("v").map(v => v.text_content()).unwrap_or(""), false)
    "b" => {
      let raw = cell_el.child("v").map(v => v.text_content()).unwrap_or("")
      (if raw.trim() == "1" { "TRUE" } else { "FALSE" }, false)
    }
    _ => {
      let raw = cell_el.child("v").map(v => v.text_content()).unwrap_or("")
      let formatted = format_xlsx_numeric(raw)
      (formatted, !formatted.is_empty())
    }
  }
}

///|
/// Extract a bounded spreadsheet slice from an XLSX binary package.
pub fn extract_xlsx(
  bytes : Bytes,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let zip = match open_zip_directory(bytes) {
    Ok(z) => z
    Err(msg) => return Err(msg)
  }
  let wb_xml = match zip.read_entry_text("xl/workbook.xml") {
    Ok(Some(xml)) => xml
    Ok(None) => return Err("Missing xl/workbook.xml")
    Err(msg) => return Err(msg)
  }
  let rels_xml = match zip.read_entry_text("xl/_rels/workbook.xml.rels") {
    Ok(Some(xml)) => xml
    Ok(None) => return Err("Missing xl/_rels/workbook.xml.rels")
    Err(msg) => return Err(msg)
  }
  let sheets = parse_workbook_sheets(wb_xml, rels_xml)
  guard !sheets.is_empty() else {
    return Err("Workbook contains no worksheets")
  }

  guard parse_xlsx_target(excerpt.start, excerpt.end)
    is Some((requested_sheet, r1, c1, r2, c2)) else {
    return Err("Unsupported Excel range: \{excerpt.start.unwrap_or("")}")
  }
  let selected_sheet = match requested_sheet {
    Some(name) => {
      let mut found : WorkbookSheet? = None
      for s in sheets {
        if s.name == name {
          found = Some(s)
          break
        }
      }
      if found is None {
        let lower = ascii_lower(name)
        for s in sheets {
          if ascii_lower(s.name) == lower {
            found = Some(s)
            break
          }
        }
      }
      match found {
        Some(s) => s
        None => return Err("Worksheet not found: \{name}")
      }
    }
    None => sheets[0]
  }

  let sheet_xml = match zip.read_entry_text(selected_sheet.path) {
    Ok(Some(xml)) => xml
    Ok(None) => return Err("Missing worksheet XML: \{selected_sheet.path}")
    Err(msg) => return Err(msg)
  }
  let shared = match zip.read_entry_text("xl/sharedStrings.xml") {
    Ok(Some(xml)) => parse_shared_strings(xml)
    _ => []
  }

  let ctx = excerpt.context.unwrap_or(2).clamp(min=0, max=4)
  let mut win_r1 = if r1 > ctx { r1 - ctx } else { 1 }
  let mut win_r2 = r2 + ctx
  if win_r2 - win_r1 + 1 > MaxSheetRows {
    // Keep target start visible; cap total rows.
    win_r1 = if r1 > 1 { r1 - 1 } else { 1 }
    win_r2 = win_r1 + MaxSheetRows - 1
  }
  let mut win_c1 = if c1 > 1 { c1 - 1 } else { 1 }
  let mut win_c2 = c2 + 1
  if win_c2 - win_c1 + 1 > MaxSheetCols {
    win_c1 = c1
    win_c2 = win_c1 + MaxSheetCols - 1
  }
  let truncated = r2 - r1 + 1 > MaxSheetRows || c2 - c1 + 1 > MaxSheetCols

  guard parse_xml(sheet_xml) is Some(sheet_root) &&
    sheet_root.child("sheetData") is Some(sheet_data) else {
    return Err("Malformed worksheet XML")
  }
  // Collect ONLY cells inside the excerpt window + optional row 1 header!
  let cell_map : Map[(Int32, Int32), (String, Bool)] = Map([])
  let mut max_seen_row = 0
  let mut max_seen_col = 0
  let mut header_row_has_data = false
  let mut row_cursor = 0
  for row_el in sheet_data.children_named("row") {
    let row_num = match row_el.attr("r").bind(r => parse_pos_int(r)) {
      Some(r) => r
      None => row_cursor + 1
    }
    row_cursor = row_num
    if row_num > max_seen_row {
      max_seen_row = row_num
    }
    let keep_row = (row_num >= win_r1 && row_num <= win_r2) ||
      (win_r1 > 1 && row_num == 1)
    if !keep_row {
      continue
    }
    let mut col_cursor = 0
    for cell_el in row_el.children_named("c") {
      let (cr, cc) = match cell_el.attr("r").bind(r => parse_excel_cell(r)) {
        Some((r, c)) => (r, c)
        None => (row_num, col_cursor + 1)
      }
      col_cursor = cc
      if cc > max_seen_col {
        max_seen_col = cc
      }
      if cc >= win_c1 && cc <= win_c2 {
        let (value, numeric) = format_xlsx_cell_value(cell_el, shared)
        if !value.is_empty() {
          cell_map[(cr, cc)] = (value, numeric)
          if cr == 1 {
            header_row_has_data = true
          }
        }
      }
    }
  }

  // Trim completely empty leading/trailing context rows while always keeping target.
  let row_has_data = (row_num : Int32) => {
    for c in win_c1..<=win_c2 {
      if cell_map.contains((row_num, c)) {
        return true
      }
    }
    false
  }
  if max_seen_row > 0 && win_r2 > max_seen_row {
    win_r2 = if r2 > max_seen_row { r2 } else { max_seen_row }
  }
  while win_r2 > r2 && !row_has_data(win_r2) {
    win_r2 -= 1
  }
  while win_r1 < r1 && !row_has_data(win_r1) {
    win_r1 += 1
  }
  if max_seen_col > 0 && win_c2 > max_seen_col {
    win_c2 = if c2 > max_seen_col { c2 } else { max_seen_col }
  }

  let col_headers : Array[String] = []
  for c in win_c1..<=win_c2 {
    col_headers.push(excel_col_name(c))
  }

  // Check Option B focus across target cells.
  let mut any_focus_matched = false
  if excerpt.focus is Some(spec) {
    for r in r1..<=r2 {
      for c in c1..<=c2 {
        if cell_map.get((r, c)) is Some((val, _)) &&
          match_focus_span(val, spec) is Some(_) {
          any_focus_matched = true
          break
        }
      }
      if any_focus_matched {
        break
      }
    }
  }

  let build_row = (row_num : Int32, is_header : Bool, ellipsis_before : Bool) => {
    let cells : Array[SheetCell] = []
    for c in win_c1..<=win_c2 {
      let is_target = row_num >= r1 && row_num <= r2 && c >= c1 && c <= c2
      let (text, numeric) = cell_map.get((row_num, c)).unwrap_or(("", false))
      let active_focus = if is_target && any_focus_matched {
        excerpt.focus
      } else {
        None
      }
      let (runs, matched, _) = apply_focus_to_text(
        text,
        active_focus,
        max_chars=120,
      )
      cells.push({
        col: c,
        runs,
        target: is_target,
        has_focus: matched,
        numeric,
      })
    }
    ({ row_number: row_num, is_header, cells, ellipsis_before, } : SheetRow)
  }

  let rows : Array[SheetRow] = []
  if win_r1 > 1 && header_row_has_data {
    rows.push(build_row(1, true, false))
  }
  for r in win_r1..<=win_r2 {
    let ellipsis = r == win_r1 && win_r1 > 2 && header_row_has_data
    rows.push(build_row(r, r == 1, ellipsis))
  }

  let start_cell = "\{excel_col_name(c1)}\{r1}"
  let end_cell = "\{excel_col_name(c2)}\{r2}"
  let range_str = if start_cell == end_cell {
    start_cell
  } else {
    "\{start_cell}:\{end_cell}"
  }
  Ok(
    Sheet(
      sheet_name=Some(selected_sheet.name),
      col_headers~,
      rows~,
      resolved_location=Some("\{selected_sheet.name}!\{range_str}"),
      truncated~,
      focus_matched=any_focus_matched,
    ),
  )
}
