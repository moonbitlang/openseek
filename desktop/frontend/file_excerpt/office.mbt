// Partial AST extractors for Office documents (DOCX, XLSX, PPTX) built
// directly on `office.mbt` (`moonbitlang/docx2html`, `moonbitlang/mbtexcel`,
// and `moonbitlang/pptx`), delegating windowing to shared helpers.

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
  out : Array[InlineRun],
) -> Unit {
  for node in nodes {
    match node {
      Text(t) if !t.is_empty() =>
        out.push(InlineRun::plain(t, bold~, italic~, underline~, strike~))
      Tab | Break(_) => out.push(InlineRun::plain(" "))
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
      Field(result~, ..) if !result.is_empty() =>
        out.push(InlineRun::plain(result))
      _ => ()
    }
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
  let blocks : Array[BlockKind] = []
  let para_idx : Map[Int32, Int32] = Map([])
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
        para_idx[p_ord] = blocks.length()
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
        let rows : Array[Array[String]] = []
        for r_i, row in trows {
          guard row is TableRow(children=cells, ..) else { continue }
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
          if r_i == 0 {
            headers.append(vals)
          } else {
            rows.push(vals)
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
  let (t_start, t_end, t_row, t_col) = match parse_anchor(excerpt) {
    Some(DocxParagraph(start~, end~)) => {
      guard para_idx.get(start) is Some(s) else {
        return Err("Paragraph p[\{start}] not found")
      }
      (s, para_idx.get(end).unwrap_or(s).max(s), None, None)
    }
    Some(DocxTable(table~, row~, col~)) => {
      guard table_idx.get(table) is Some(s) else {
        return Err("Table t[\{table}] not found")
      }
      (s, s, row, col)
    }
    Some(BlockRange(start~, end~)) => {
      let s = (start - 1).clamp(min=0, max=blocks.length() - 1)
      (s, (end - 1).clamp(min=s, max=blocks.length() - 1), None, None)
    }
    Some(HeadingAnchor(query)) =>
      match find_heading_section(blocks, query) {
        Ok((s, e)) => (s, e, None, None)
        Err(msg) => return Err(msg)
      }
    _ => (0, (blocks.length() - 1).min(2), None, None)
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
    ),
  )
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
  let sheets = wb.get_sheet_list()
  guard !sheets.is_empty() else { return Err("Workbook contains no sheets") }
  let (req_sheet, r1, c1, r2, c2) = match parse_anchor(excerpt) {
    Some(SheetRange(sheet~, r1~, c1~, r2~, c2~, ..)) => (sheet, r1, c1, r2, c2)
    _ => (None, 1, 1, 6, 6)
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
  let (max_r, max_c) = match wb.sheet(sheet_name) {
    Some(ws) => (ws.max_row().max(r2), ws.max_col().max(c2))
    None => (r2, c2)
  }
  let s1 = (@mbtexcel.column_number_to_name(c1) catch { _ => "A" }) +
    r1.to_string()
  let s2 = (@mbtexcel.column_number_to_name(c2) catch { _ => "A" }) +
    r2.to_string()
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
        (wb.get_cell_value_rc(sheet_name, r, c) catch { _ => None }).unwrap_or(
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
  shape_ranges : Array[(Int32, Int32)],
) -> Unit {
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
      if blocks.length() > first_idx {
        shape_ranges.push((first_idx, blocks.length() - 1))
      }
    }
    Group(grp) =>
      for ch in grp.children {
        collect_pptx_shape(ch, blocks, shape_ranges)
      }
    GraphicFrame({ content: TableContent(tbl), .. }) => {
      let headers : Array[String] = []
      let rows : Array[Array[String]] = []
      for r_i, row in tbl.rows {
        let vals = row.cells.map(c => {
          c.text_body.map(tb => normalize_ws(tb.plain_text())).unwrap_or("")
        })
        if r_i == 0 {
          headers.append(vals)
        } else {
          rows.push(vals)
        }
      }
      if !headers.is_empty() || !rows.is_empty() {
        let idx = blocks.length()
        blocks.push(
          DocTable(
            headers~,
            rows~,
            target_row=None,
            target_col=None,
            focus=None,
          ),
        )
        shape_ranges.push((idx, idx))
      }
    }
    _ => ()
  }
}

///|
/// Extract a bounded single-slide excerpt from a `.pptx` deck using
/// `@pptx_pres.Presentation::open` and on-demand `slide_at(index)`.
pub fn extract_pptx(
  bytes : Bytes,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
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
    _ => (1, None, None)
  }
  guard slide_num >= 1 && slide_num <= total_slides else {
    return Err("Slide \{slide_num} out of range")
  }
  let slide = pres.slide_at(slide_num - 1) catch {
    _ => return Err("Could not read slide \{slide_num}")
  }
  let blocks : Array[BlockKind] = []
  let shape_ranges : Array[(Int32, Int32)] = []
  for sp in slide.shapes {
    collect_pptx_shape(sp, blocks, shape_ranges)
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
