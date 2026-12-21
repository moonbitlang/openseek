// Partial AST extractors for Office documents (DOCX, XLSX, PPTX) built
// directly on `office.mbt` (`moonbitlang/docx2html`, `moonbitlang/mbtexcel`,
// and `moonbitlang/pptx`) with bounded ZIP/XML resource limits.

///|
const MaxOfficePackageBytes : Int32 = 20 * 1024 * 1024

///|
const MaxOfficeEntries : Int32 = 2048

///|
const MaxOfficeEntryBytes : Int32 = 16 * 1024 * 1024

///|
const MaxOfficeTotalBytes : Int32 = 48 * 1024 * 1024

///|
fn preflight_office_zip(bytes : Bytes) -> Result[@zip.Archive, String] {
  try
    @zip.read_all(
      bytes.exact_view(),
      limits=@zip.ReadLimits(
        max_package_bytes=MaxOfficePackageBytes,
        max_entries=MaxOfficeEntries,
        max_entry_uncompressed_bytes=MaxOfficeEntryBytes,
        max_total_uncompressed_bytes=MaxOfficeTotalBytes,
      ),
    )
  catch {
    _ => Err("Invalid or oversized Office archive")
  } noraise {
    archive => Ok(archive)
  }
}

///|
fn docx_heading_level(props : @docx_doc.ParagraphProperties) -> Int32? {
  alt(@docx_inspect.heading_level(props), () => {
    let is_title = (raw : String) => {
      let low = raw.trim().to_owned().to_lower()
      if low == "title" || low == "标题" {
        Some(1)
      } else {
        None
      }
    }
    alt(props.style_name.bind(is_title), () => props.style_id.bind(is_title))
  })
}

///|
fn collect_docx_runs(
  nodes : Array[@docx_doc.DocumentElement],
  bold~ : Bool = false,
  italic~ : Bool = false,
  underline~ : Bool = false,
  strike~ : Bool = false,
  depth~ : Int32 = 0,
  out : Array[InlineRun],
) -> Unit {
  if depth >= MaxAstDepth {
    return
  }
  for node in nodes {
    match node {
      Text(t) if !t.is_empty() =>
        out.push(InlineRun::plain(t, bold~, italic~, underline~, strike~))
      Tab | Break(_) => out.push(InlineRun::plain(" "))
      Checkbox(checked) =>
        out.push(InlineRun::plain(if checked { "☑ " } else { "☐ " }))
      Run(children~, properties~) =>
        collect_docx_runs(
          children,
          bold=bold || properties.is_bold,
          italic=italic || properties.is_italic,
          underline=underline || properties.is_underline,
          strike=strike || properties.is_strikethrough,
          depth=depth + 1,
          out,
        )
      Hyperlink(children~, ..) =>
        collect_docx_runs(
          children,
          bold~,
          italic~,
          underline~,
          strike~,
          depth=depth + 1,
          out,
        )
      Field(result~, ..) if !result.is_empty() =>
        out.push(InlineRun::plain(result))
      _ => ()
    }
  }
}

///|
/// Extract a bounded partial excerpt from a `.docx` package using `@docx_pkg`
/// with tight ZIP and XML budgets.
fn extract_docx(
  bytes : Bytes,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let archive = match preflight_office_zip(bytes) {
    Ok(a) => a
    Err(err) => return Err(err)
  }
  let budget = @docx_xml.xml_read_budget(
    max_source_units=MaxOfficeEntryBytes,
    max_tokens=1_000_000,
    max_materialized_chars=MaxOfficeEntryBytes,
    max_token_chars=1_000_000,
  )
  let annotated = @docx_pkg.read_docx_annotated_archive_tolerant_limited(
    archive, budget,
  ) catch {
    _ => return Err("Invalid DOCX package")
  }
  guard annotated.result().document is Document(children~, ..) else {
    return Err("Invalid DOCX body")
  }
  let blocks : Array[BlockKind] = []
  let para_blocks : Array[(Int32, Int32)] = []
  let table_idx : Map[Int32, Int32] = Map([])
  let mut p_ord = 0
  let mut t_ord = 0
  for child in children {
    match child {
      Paragraph(children=inlines, properties~) => {
        p_ord += 1
        let runs : Array[InlineRun] = []
        collect_docx_runs(inlines, runs)
        if normalize_ws(flatten_runs(runs)).is_empty() {
          continue
        }
        para_blocks.push((p_ord, blocks.length()))
        blocks.push(
          match docx_heading_level(properties) {
            Some(level) => Heading(level~, runs~)
            None =>
              Paragraph(runs~, bullet=properties.numbering.map(_ => "•"))
          },
        )
      }
      Table(children=trows, ..) => {
        t_ord += 1
        let headers : Array[String] = []
        let rows : Array[(Int32, Array[String])] = []
        let mut row_ord = 0
        for row in trows {
          guard row is TableRow(children=cells, ..) else { continue }
          row_ord += 1
          let vals = cells.map(cell => {
            match cell {
              TableCell(children=kids, ..) =>
                kids
                .iter()
                .map(ch => normalize_ws(ch.to_raw_text()))
                .filter(s => !s.is_empty())
                .collect()
                .join(" ")
              _ => ""
            }
          })
          if row_ord == 1 {
            headers.append(vals)
          } else {
            rows.push((row_ord, vals))
          }
        }
        if !headers.is_empty() || !rows.is_empty() {
          table_idx[t_ord] = blocks.length()
          blocks.push(
            DocTable(
              headers~,
              rows~,
              target_row=None,
              target_col=None,
              focus=None,
            ),
          )
        }
      }
      _ => ()
    }
  }
  guard !blocks.is_empty() else {
    return Err("Document has no readable blocks")
  }
  let (t_start, t_end, t_row, t_col, open_override) = match
    parse_anchor(excerpt) {
    Some(DocxParagraph(start~, end~)) => {
      let mut first : Int32? = None
      let mut last : Int32? = None
      for pair in para_blocks {
        let (ord, b_idx) = pair
        if ord >= start && ord <= end {
          if first is None {
            first = Some(b_idx)
          }
          last = Some(b_idx)
        }
      }
      guard first is Some(s) && last is Some(e) else {
        return Err("Paragraph p[\{start}] not found")
      }
      (s, e, None, None, None)
    }
    Some(DocxTable(table~, row~, col~)) => {
      guard table_idx.get(table) is Some(s) else {
        return Err("Table t[\{table}] not found")
      }
      if blocks[s] is DocTable(headers~, rows~, ..) {
        let row_len = (rn : Int32) => {
          if rn == 1 && !headers.is_empty() {
            Some(headers.length())
          } else {
            let mut found : Int32? = None
            for pair in rows {
              if pair.0 == rn {
                found = Some(pair.1.length())
                break
              }
            }
            found
          }
        }
        match (row, col) {
          (Some(r), Some(c)) =>
            if !(row_len(r) is Some(ncols) && c >= 1 && c <= ncols) {
              return Err("Table cell r[\{r}]/c[\{c}] out of range")
            }
          (Some(r), None) =>
            if row_len(r) is None {
              return Err("Table row r[\{r}] out of range")
            }
          (None, Some(c)) => {
            let max_cols = rows
              .iter()
              .fold(init=headers.length(), (acc, pair) => {
                acc.max(pair.1.length())
              })
            guard c >= 1 && c <= max_cols else {
              return Err("Table column c[\{c}] out of range")
            }
          }
          (None, None) => ()
        }
      }
      (s, s, row, col, None)
    }
    Some(BlockRange(start~, end~)) => {
      guard start <= blocks.length() else {
        return Err("Block b[\{start}] out of range")
      }
      let s = start - 1
      (s, (end - 1).clamp(min=s, max=blocks.length() - 1), None, None, None)
    }
    Some(HeadingAnchor(query)) =>
      match find_heading_section(blocks, query) {
        Ok((s, e)) => {
          let mut p_override : String? = None
          for pair in para_blocks {
            if pair.1 == s {
              p_override = Some("/docx/body/p[\{pair.0}]")
              break
            }
          }
          (s, e, None, None, p_override)
        }
        Err(msg) => return Err(msg)
      }
    None if !has_explicit_bounds(excerpt) =>
      (0, (blocks.length() - 1).min(2), None, None, None)
    _ => return Err("Unsupported DOCX excerpt location")
  }
  Ok(
    slice_doc_blocks(
      blocks,
      t_start,
      t_end,
      excerpt.context.unwrap_or(1).clamp(min=0, max=4),
      excerpt.focus,
      location=None,
      table_row=t_row,
      table_col=t_col,
      open_override~,
    ),
  )
}

///|
/// Extract a bounded sheet slice from an `.xlsx` workbook using `@mbtexcel`
/// with O(1) indexed cell lookup.
fn extract_xlsx(
  bytes : Bytes,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let limits = @xlsx.ReadLimits::with_values(
    max_package_bytes=MaxOfficePackageBytes,
    max_entry_uncompressed_bytes=MaxOfficeEntryBytes,
    max_total_uncompressed_bytes=MaxOfficeTotalBytes,
    max_materialized_cells=250_000,
  ) catch {
    _ => return Err("Invalid XLSX limits")
  }
  let wb = @mbtexcel.read(bytes.exact_view(), limits~) catch {
    _ => return Err("Invalid XLSX package")
  }
  let sheets = wb.get_sheet_list()
  guard !sheets.is_empty() else { return Err("Workbook contains no sheets") }
  let (req_sheet, explicit_bounds) = match parse_anchor(excerpt) {
    Some(SheetRange(sheet~, r1~, c1~, r2~, c2~, ..)) =>
      (sheet, Some((r1, c1, r2, c2)))
    None if !has_explicit_bounds(excerpt) => (None, None)
    _ => return Err("Invalid worksheet range")
  }
  let sheet_name = match req_sheet {
    Some(want) => {
      let low = want.to_lower()
      guard alt(sheets.iter().find_first(n => n == want), () => {
          sheets.iter().find_first(n => n.to_lower() == low)
        })
        is Some(name) else {
        return Err("Worksheet \"\{want}\" not found")
      }
      name
    }
    None => sheets[0]
  }
  guard wb.sheet(sheet_name) is Some(ws) else {
    return Err("Worksheet \"\{sheet_name}\" not found")
  }
  let (r1, c1, r2, c2) = match explicit_bounds {
    Some(bounds) => bounds
    None =>
      (1, 1, ws.max_row().clamp(min=1, max=6), ws.max_col().clamp(min=1, max=6))
  }
  let max_r = ws.max_row().max(r2)
  let max_c = ws.max_col().max(c2)
  let s1 = canonical_cell_ref(c1, r1).unwrap_or("A1")
  let s2 = canonical_cell_ref(c2, r2).unwrap_or(s1)
  let range = if s1 == s2 { s1 } else { "\{s1}:\{s2}" }
  Ok(
    slice_sheet(
      max_r,
      max_c,
      r1,
      c1,
      r2,
      c2,
      excerpt.context.unwrap_or(1).clamp(min=0, max=4),
      excerpt.focus,
      sheet_name=Some(sheet_name),
      location=Some(SheetLocation(sheet=Some(sheet_name), range~)),
      cell_at=(r, c) => {
        (wb.get_cell_value_from_worksheet_rc(ws, r, c) catch { _ => None }).unwrap_or(
          "",
        )
      },
    ),
  )
}

///|
// ---- PPTX (`moonbitlang/pptx` single-slide AST via `Presentation::slide_at`) ----

///|
fn collect_pptx_shape(
  shape : @pptx_slide.Shape,
  blocks : Array[BlockKind],
  depth~ : Int32 = 0,
) -> Unit {
  if depth >= MaxAstDepth {
    return
  }
  match shape {
    AutoShape(sp) => {
      let mut is_title = false
      if sp.placeholder is Some(ph) {
        match ph.kind() {
          Title | CtrTitle => is_title = true
          SldNum | Ftr | Dt => return
          _ => ()
        }
      }
      guard sp.text_body is Some(tb) else { return }
      let first_idx = blocks.length()
      for p in tb.paragraphs {
        let runs : Array[InlineRun] = []
        for item in p.content {
          match item {
            RunContent(r) if !r.text.is_empty() =>
              runs.push(
                InlineRun::plain(
                  r.text,
                  bold=r.properties.bold.unwrap_or(false),
                  italic=r.properties.italic.unwrap_or(false),
                  underline=r.properties.underline is Some(u) && u != UlNone,
                  strike=r.properties.strikethrough is Some(s) &&
                    s != StNoStrike,
                ),
              )
            FieldContent(f) if !f.text.is_empty() =>
              runs.push(InlineRun::plain(f.text))
            Break(_) => runs.push(InlineRun::plain(" "))
            _ => ()
          }
        }
        if !normalize_ws(flatten_runs(runs)).is_empty() {
          blocks.push(
            if is_title && blocks.length() == first_idx {
              Heading(level=2, runs~)
            } else {
              Paragraph(runs~, bullet=None)
            },
          )
        }
      }
    }
    Group(grp) =>
      for ch in grp.children {
        collect_pptx_shape(ch, blocks, depth=depth + 1)
      }
    GraphicFrame({ content: TableContent(tbl), .. }) => {
      let headers : Array[String] = []
      let rows : Array[(Int32, Array[String])] = []
      for r_i, row in tbl.rows {
        let vals = row.cells.map(c => {
          c.text_body.map(tb => normalize_ws(tb.plain_text())).unwrap_or("")
        })
        if r_i == 0 {
          headers.append(vals)
        } else {
          rows.push((r_i + 1, vals))
        }
      }
      if !headers.is_empty() || !rows.is_empty() {
        blocks.push(
          DocTable(
            headers~,
            rows~,
            target_row=None,
            target_col=None,
            focus=None,
          ),
        )
      }
    }
    _ => ()
  }
}

///|
/// Extract a bounded single-slide excerpt from a `.pptx` deck using
/// `preflight_office_zip` + `@pptx_pres.Presentation::open` + `slide_at`.
fn extract_pptx(
  bytes : Bytes,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  guard preflight_office_zip(bytes) is Ok(_) else {
    return Err("Invalid or oversized PPTX archive")
  }
  let raw = FixedArray::makei(bytes.length(), i => bytes[i])
  let pres = @pptx_pres.Presentation::open(raw) catch {
    _ => return Err("Invalid PPTX package")
  }
  let total_slides = pres.slide_count() catch {
    _ => return Err("Presentation contains no slides")
  }
  guard total_slides > 0 else { return Err("Presentation contains no slides") }
  let (slide_num, shape_start, shape_end) = match parse_anchor(excerpt) {
    Some(Slide(slide~, shape_start~, shape_end~)) =>
      (slide, shape_start, shape_end)
    None if !has_explicit_bounds(excerpt) => (1, None, None)
    _ => return Err("Unsupported PPTX excerpt location")
  }
  guard slide_num >= 1 && slide_num <= total_slides else {
    return Err("Slide \{slide_num} out of range")
  }
  let slide = pres.slide_at(slide_num - 1) catch {
    _ => return Err("Could not read slide \{slide_num}")
  }
  let blocks : Array[BlockKind] = []
  let shape_ranges : Array[(Int32, Int32, Int32)] = []
  for idx, sp in slide.shapes {
    let first_idx = blocks.length()
    collect_pptx_shape(sp, blocks)
    if blocks.length() > first_idx {
      shape_ranges.push((idx + 1, first_idx, blocks.length() - 1))
    }
  }
  guard !blocks.is_empty() else {
    return Err("Slide \{slide_num} contains no text")
  }
  let (ts, te) = match shape_start {
    Some(s) => {
      let end_ord = shape_end.unwrap_or(s)
      let mut first : Int32? = None
      let mut last : Int32? = None
      for item in shape_ranges {
        let (ord, b_start, b_end) = item
        if ord >= s && ord <= end_ord {
          if first is None {
            first = Some(b_start)
          }
          last = Some(b_end)
        }
      }
      guard first is Some(bs) && last is Some(be) else {
        return Err("Shape shape[\{s}] not found on slide \{slide_num}")
      }
      (bs, be)
    }
    None => (0, blocks.length() - 1)
  }
  Ok(
    slice_doc_blocks(
      blocks,
      ts,
      te,
      excerpt.context.unwrap_or(1).clamp(min=0, max=4),
      excerpt.focus,
      location=Some(SlideLocation(page=slide_num, total=Some(total_slides))),
      plain_when_unfocused=shape_start is None,
    ),
  )
}
