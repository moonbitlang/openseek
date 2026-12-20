// Partial extractors for Markdown (`@cmark`), CSV/TSV, and syntax-highlighted
// Code/Text files (`@syntax_languages` + `@model` + `@services`).

///|
fn code_language(ext : String?, name : String) -> String {
  let low_name = name.to_lower()
  if low_name == "moon.pkg" || low_name == "moon.mod" {
    return "moon_config"
  }
  match ext.unwrap_or("").to_lower() {
    "mbt" | "mbtx" | "mbti" => "moonbit"
    "ts" | "mts" | "cts" => "typescript"
    "tsx" => "tsx"
    "js" | "mjs" | "cjs" => "javascript"
    "jsx" => "jsx"
    "py" => "python"
    "rs" => "rust"
    "go" => "go"
    "json" | "jsonl" => "json"
    "css" => "css"
    "html" | "htm" | "svg" => "html"
    "xml" => "xml"
    "yaml" | "yml" => "yaml"
    "sh" | "bash" | "zsh" => "bash"
    "sql" => "sql"
    "c" | "h" => "c"
    "cc" | "cpp" | "hpp" => "cpp"
    other => other
  }
}

///|
fn tokenize_code_lines(
  lines : Array[String],
  lang : String,
  win_start : Int32,
  win_end : Int32,
) -> Array[Array[InlineRun]] {
  guard @syntax_languages.create_tokenizer(lang) is Some(tokenizer) else {
    return []
  }
  let line_views = lines.map(line => line[:])
  let current = Ref(0)
  let sink = @highlight.TokenSink::new(Repair, next_line=k => {
    if k < 1 || k >= line_views.length() - current.val {
      None
    } else {
      Some(line_views[current.val + k])
    }
  })
  let mut state = tokenizer.initial
  let result : Array[Array[InlineRun]] = []
  for i in 0..<=win_end {
    current.val = i
    sink.clear()
    state = tokenizer.tokenize_line(line_views[i], state, sink)
    if i < win_start {
      continue
    }
    let line = lines[i]
    let tokens = @model.line_tokens_from_engine_tokens(
      line,
      sink.tokens(),
      @services.language_id_codec,
    ).inflate()
    let runs : Array[InlineRun] = []
    let mut offset = 0
    for t_idx in 0..<tokens.get_count() {
      let end_offset = tokens.get_end_offset(t_idx)
      if offset < end_offset && end_offset <= line.length() {
        let cls = tokens.get_class_name(t_idx)
        runs.push({
          text: line.exact_view(start=offset, end=end_offset).to_owned(),
          bold: false,
          italic: false,
          underline: false,
          strike: false,
          code: false,
          syntax_class: if cls.is_empty() {
            None
          } else {
            Some(cls)
          },
          highlight: false,
        })
      }
      offset = end_offset
    }
    if runs.is_empty() && !line.is_empty() {
      runs.push(InlineRun::plain(line))
    }
    result.push(runs)
  }
  result
}

///|
/// Extract a bounded syntax-highlighted line window from a code or text file.
pub fn extract_code(
  text : String,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let raw_lines = text
    .replace(old="\r\n", new="\n")
    .split("\n")
    .map(v => v.to_owned())
    .collect()
  let total = raw_lines.length()
  guard total > 0 else { return Err("File is empty") }
  let (t1, t2) = match excerpt.anchor() {
    Some(Lines(start~, end~)) => (start, end)
    _ => (1, total.min(10))
  }
  let ts = (t1 - 1).clamp(min=0, max=total - 1)
  let te = (t2 - 1).clamp(min=ts, max=total - 1)
  let ctx = excerpt.context.unwrap_or(2).clamp(min=0, max=4)
  let win_start = (ts - ctx).max(0)
  let win_end = (te + ctx).min(total - 1).min(win_start + MaxCodeLines - 1)
  let lang = code_language(excerpt.file.extension, excerpt.file.name)
  let tokenized = tokenize_code_lines(raw_lines, lang, win_start, win_end)
  let mut any_focus = false
  let lines : Array[CodeLine] = []
  for idx in win_start..<=win_end {
    let is_target = idx >= ts && idx <= te
    let base_runs = if tokenized.length() > idx - win_start {
      tokenized[idx - win_start]
    } else {
      [InlineRun::plain(raw_lines[idx])]
    }
    let (runs, matched, _) = apply_focus_to_runs(
      base_runs,
      if is_target {
        excerpt.focus
      } else {
        None
      },
      max_chars=240,
    )
    if matched {
      any_focus = true
    }
    lines.push({ number: idx + 1, runs, target: is_target, has_focus: matched, })
  }
  let loc = if te > ts { "L\{ts + 1}–L\{te + 1}" } else { "L\{ts + 1}" }
  Ok(
    Code(
      language=lang,
      lines~,
      resolved_location=Some(loc),
      truncated=te - ts + 1 > MaxCodeLines,
      focus_matched=any_focus,
    ),
  )
}

///|
fn parse_csv_row(line : String, delimiter : Char) -> Array[String] {
  let cells : Array[String] = []
  let cur = StringBuilder()
  let mut in_quotes = false
  let mut i = 0
  let n = line.length()
  while i < n {
    let ch = line.code_unit_at(i).to_int().unsafe_to_char()
    if in_quotes {
      if ch == '"' {
        if i + 1 < n && line.code_unit_at(i + 1) == '"' {
          cur.write_char('"')
          i += 2
        } else {
          in_quotes = false
          i += 1
        }
      } else {
        cur.write_char(ch)
        i += 1
      }
    } else if ch == '"' && cur.is_empty() {
      in_quotes = true
      i += 1
    } else if ch == delimiter {
      cells.push(cur.to_string().trim().to_owned())
      cur.reset()
      i += 1
    } else {
      cur.write_char(ch)
      i += 1
    }
  }
  cells.push(cur.to_string().trim().to_owned())
  cells
}

///|
/// Extract a bounded CSV/TSV table slice using line or spreadsheet anchors.
pub fn extract_csv(
  text : String,
  excerpt : @workspace_file_ref.FileExcerptRef,
  delimiter~ : Char = ',',
) -> Result[ExcerptContent, String] {
  let parsed : Array[Array[String]] = []
  for raw in text.replace(old="\r\n", new="\n").split("\n") {
    if !raw.trim().is_empty() {
      parsed.push(parse_csv_row(raw.to_owned(), delimiter))
    }
  }
  guard !parsed.is_empty() else { return Err("CSV is empty") }
  let max_cols = parsed.iter().fold(init=1, (acc, r) => acc.max(r.length()))
  let (r1, c1, r2, c2) = match excerpt.anchor() {
    Some(Lines(start~, end~)) => (start, 1, end, max_cols)
    Some(SheetRange(r1~, c1~, r2~, c2~, ..)) => (r1, c1, r2, c2)
    _ => (1, 1, parsed.length().min(6), max_cols)
  }
  let ctx = excerpt.context.unwrap_or(1).clamp(min=0, max=4)
  let row_lo = (r1 - ctx).max(1)
  let row_hi = (r2 + ctx).min(parsed.length()).min(row_lo + MaxSheetRows - 1)
  let col_lo = (c1 - ctx).max(1)
  let col_hi = (c2 + ctx).min(max_cols).min(col_lo + MaxSheetCols - 1)
  let include_header = row_lo > 1
  let row_nums : Array[Int32] = []
  if include_header {
    row_nums.push(1)
  }
  for r in row_lo..<=row_hi {
    row_nums.push(r)
  }
  let col_headers : Array[String] = []
  for c in col_lo..<=col_hi {
    col_headers.push(
      @mbtexcel.column_number_to_name(c) catch {
        _ => c.to_string()
      },
    )
  }
  let mut any_focus = false
  let rows : Array[SheetRow] = []
  for idx, r in row_nums {
    let row = parsed[r - 1]
    let cells : Array[SheetCell] = []
    for c in col_lo..<=col_hi {
      let val = if c - 1 < row.length() { row[c - 1] } else { "" }
      let is_target = r >= r1 && r <= r2 && c >= c1 && c <= c2
      let (runs, matched, _) = apply_focus_to_text(
        val,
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
        numeric: looks_numeric(val),
      })
    }
    rows.push({
      row_number: r,
      is_header: r == 1,
      cells,
      ellipsis_before: idx == 1 && include_header && row_lo > 2,
    })
  }
  Ok(
    Sheet(
      sheet_name=None,
      col_headers~,
      rows~,
      resolved_location=excerpt.location_label(),
      truncated=r2 - r1 + 1 > MaxSheetRows || c2 - c1 + 1 > MaxSheetCols,
      focus_matched=any_focus,
    ),
  )
}

///|
fn cmark_inline_runs(
  inline : @cmark.Inline,
  bold~ : Bool = false,
  italic~ : Bool = false,
  strike~ : Bool = false,
  out : Array[InlineRun],
) -> Unit {
  match inline {
    Text(t) =>
      if !t.v.is_empty() {
        out.push({
          text: t.v,
          bold,
          italic,
          underline: false,
          strike,
          code: false,
          syntax_class: None,
          highlight: false,
        })
      }
    CodeSpan(cs) => {
      let code = cs.v.code()
      if !code.is_empty() {
        out.push({
          text: code,
          bold,
          italic,
          underline: false,
          strike,
          code: true,
          syntax_class: None,
          highlight: false,
        })
      }
    }
    StrongEmphasis(em) =>
      cmark_inline_runs(em.v.inline, bold=true, italic~, strike~, out)
    Emphasis(em) =>
      cmark_inline_runs(em.v.inline, bold~, italic=true, strike~, out)
    ExtStrikethrough(st) =>
      cmark_inline_runs(st.v.0, bold~, italic~, strike=true, out)
    Link(l) => cmark_inline_runs(l.v.text, bold~, italic~, strike~, out)
    Inlines(items) =>
      for item in items.v {
        cmark_inline_runs(item, bold~, italic~, strike~, out)
      }
    Break(_) => out.push(InlineRun::plain(" "))
    _ => ()
  }
}

///|
fn collect_md_blocks(
  block : @cmark.Block,
  out : Array[(RawDocBlock, Int32, Int32)],
) -> Unit {
  let loc = block.meta().loc
  let l1 = loc.first_line.0
  let l2 = loc.last_line.0
  match block {
    Blocks(items) =>
      for item in items.v.iter() {
        collect_md_blocks(item, out)
      }
    Heading(h) => {
      let runs : Array[InlineRun] = []
      cmark_inline_runs(h.v.inline, runs)
      if !normalize_ws(flatten_runs(runs)).is_empty() {
        out.push((RawHeading(level=h.v.level, runs~), l1, l2))
      }
    }
    Paragraph(p) => {
      let runs : Array[InlineRun] = []
      cmark_inline_runs(p.v.inline, runs)
      if !normalize_ws(flatten_runs(runs)).is_empty() {
        out.push((RawParagraph(runs~, bullet=None), l1, l2))
      }
    }
    BlockQuote(q) => {
      let inner : Array[(RawDocBlock, Int32, Int32)] = []
      collect_md_blocks(q.v.block, inner)
      let text = inner.iter().map(t => t.0.plain_text()).collect().join(" ")
      if !text.is_empty() {
        out.push((RawQuote(runs=[InlineRun::plain(text)]), l1, l2))
      }
    }
    CodeBlock(cb) => {
      let lang = match cb.v.info_string {
        Some(info) =>
          match @cmark.CodeBlock::language_of_info_string(info.v) {
            Some((l, _)) => l
            None => ""
          }
        None => ""
      }
      let code = cb.v.code.iter().map(l => l.v).collect().join("\n")
      out.push((RawCode(language=lang, code~), l1, l2))
    }
    List(list) => {
      let mut order = match list.v.ty {
        Ordered(start, _) => start
        Unordered(_) => 0
      }
      for item in list.v.items.iter() {
        let marker = match list.v.ty {
          Ordered(_, _) => {
            let m = "\{order}."
            order += 1
            m
          }
          Unordered(_) => "•"
        }
        let inner : Array[(RawDocBlock, Int32, Int32)] = []
        collect_md_blocks(item.v.block, inner)
        for bi, pair in inner {
          match pair.0 {
            RawParagraph(runs~, ..) if bi == 0 =>
              out.push(
                (RawParagraph(runs~, bullet=Some(marker)), pair.1, pair.2),
              )
            other => out.push((other, pair.1, pair.2))
          }
        }
      }
    }
    ExtTable(tbl) => {
      let headers : Array[String] = []
      let rows : Array[Array[String]] = []
      for row_node in tbl.v.rows.iter() {
        let cells = match row_node.0.v {
          Header(cs) | Data(cs) =>
            cs
            .iter()
            .map(c => {
              let runs : Array[InlineRun] = []
              cmark_inline_runs(c.0, runs)
              normalize_ws(flatten_runs(runs))
            })
            .collect()
          Sep(_) => continue
        }
        if headers.is_empty() {
          for c in cells {
            headers.push(c)
          }
        } else {
          rows.push(cells)
        }
      }
      if !headers.is_empty() || !rows.is_empty() {
        out.push((RawTable(headers~, rows~), l1, l2))
      }
    }
    _ => ()
  }
}

///|
/// Extract a bounded Markdown AST excerpt addressed by heading, block index, or line range.
pub fn extract_markdown(
  text : String,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let doc = @cmark.Doc::from_string(text, strict=false, cjk_friendly=true)
  let collected : Array[(RawDocBlock, Int32, Int32)] = []
  collect_md_blocks(doc.block, collected)
  guard !collected.is_empty() else { return Err("Markdown document is empty") }
  let blocks = collected.map(t => t.0)
  let mut ts = 0
  let mut te = (blocks.length() - 1).min(2)
  match excerpt.anchor() {
    Some(Heading(query)) => {
      let q = normalize_ws(query).to_lower()
      let mut hit : (Int32, Int32)? = None
      for i, b in blocks {
        if b is RawHeading(level~, ..) &&
          normalize_ws(b.plain_text()).to_lower() == q {
          hit = Some((i, level))
          break
        }
      }
      if hit is None {
        for i, b in blocks {
          if b is RawHeading(level~, ..) &&
            normalize_ws(b.plain_text()).to_lower().contains(q) {
            hit = Some((i, level))
            break
          }
        }
      }
      guard hit is Some((hi, hl)) else {
        return Err("Heading \"\{query}\" not found")
      }
      ts = hi
      te = hi
      for i in (hi + 1)..<blocks.length() {
        if blocks[i] is RawHeading(level~, ..) && level <= hl {
          break
        }
        te = i
        if te - hi >= 5 {
          break
        }
      }
    }
    Some(BlockRange(start~, end~)) => {
      ts = (start - 1).clamp(min=0, max=blocks.length() - 1)
      te = (end - 1).clamp(min=ts, max=blocks.length() - 1)
    }
    Some(Lines(start~, end~)) => {
      let mut first : Int32? = None
      let mut last : Int32? = None
      for i, pair in collected {
        if pair.2 >= start && pair.1 <= end {
          if first is None {
            first = Some(i)
          }
          last = Some(i)
        }
      }
      ts = first.unwrap_or(0)
      te = last.unwrap_or(ts)
    }
    _ => ()
  }
  let ctx = excerpt.context.unwrap_or(1).clamp(min=0, max=4)
  Ok(
    slice_doc_blocks(
      blocks,
      ts,
      te,
      ctx,
      excerpt.focus,
      resolved_location=excerpt.location_label(),
    ),
  )
}
