// Partial extractors for Code (`@syntax_languages`), CSV/TSV (shared
// `slice_sheet`), and Markdown (`@cmark` + shared `find_heading_section` /
// `slice_doc_blocks`).

///|
const MaxStatefulTokenizeLine : Int32 = 4000

///|
const MaxTokenizeLineChars : Int32 = 16_384

///|
fn code_tokenizer(
  file : @workspace_file_ref.WorkspaceFileRef,
) -> @highlight.Tokenizer? {
  alt(@syntax_languages.create_tokenizer(file.name.to_lower()), () => {
    file.extension.bind(ext => {
      @syntax_languages.create_tokenizer(ext.to_lower())
    })
  })
}

///|
fn normalize_newlines(text : String) -> String {
  text.replace_all(old="\r\n", new="\n").replace_all(old="\r", new="\n")
}

///|
/// Extract a bounded syntax-highlighted line window from a code or text file.
fn extract_code(
  text : String,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  guard !text.is_empty() else { return Err("File is empty") }
  let raw_lines = normalize_newlines(text)
    .split("\n")
    .map(v => v.to_owned())
    .collect()
  let total = raw_lines.length()
  let (t1, t2) = match parse_anchor(excerpt) {
    Some(Lines(start~, end~)) => (start, end)
    None if !has_explicit_bounds(excerpt) => (1, total.min(10))
    _ => return Err("Invalid line range")
  }
  guard t1 <= total else { return Err("Line \{t1} out of range (1..\{total})") }
  let ts = (t1 - 1).clamp(min=0, max=total - 1)
  let te = (t2 - 1).clamp(min=ts, max=total - 1)
  let ctx = excerpt.context.unwrap_or(2).clamp(min=0, max=4)
  let target_count = (te - ts + 1).min(MaxCodeLines)
  let extra = MaxCodeLines - target_count
  let win_start = (ts - ctx.min(extra / 2 + extra % 2)).max(0)
  let win_end = (ts + target_count - 1 + ctx.min(extra - (ts - win_start))).min(
    total - 1,
  )
  let tokenized : Array[Array[InlineRun]] = []
  if code_tokenizer(excerpt.file) is Some(tokenizer) {
    let mut scan_start = if win_end <= MaxStatefulTokenizeLine {
      0
    } else {
      win_start
    }
    if scan_start < win_start {
      for i in scan_start..<win_start {
        if raw_lines[i].length() > MaxTokenizeLineChars {
          scan_start = win_start
          break
        }
      }
    }
    let views = raw_lines[scan_start:win_end + 1].map(l => l[:])
    let cur = Ref(0)
    let sink = @highlight.TokenSink::new(Repair, next_line=k => {
      if k < 1 || k >= views.length() - cur.val {
        None
      } else {
        Some(views[cur.val + k])
      }
    })
    let mut state = tokenizer.initial
    for rel in 0..<views.length() {
      cur.val = rel
      let abs_i = scan_start + rel
      let line = raw_lines[abs_i]
      if line.length() > MaxTokenizeLineChars {
        state = tokenizer.initial
        if abs_i >= win_start {
          tokenized.push([InlineRun::plain(line)])
        }
        continue
      }
      sink.clear()
      state = tokenizer.tokenize_line(views[rel], state, sink)
      if abs_i < win_start {
        continue
      }
      let toks = @model.line_tokens_from_engine_tokens(
        line,
        sink.tokens(),
        @services.language_id_codec,
      ).inflate()
      let runs : Array[InlineRun] = []
      let mut off = 0
      for ti in 0..<toks.get_count() {
        let end_off = toks.get_end_offset(ti)
        if off < end_off && end_off <= line.length() {
          let cls = toks.get_class_name(ti)
          runs.push(
            InlineRun::plain(
              line.exact_view(start=off, end=end_off).to_owned(),
              syntax_class?=if cls.is_empty() { None } else { Some(cls) },
            ),
          )
        }
        off = end_off
      }
      if runs.is_empty() && !line.is_empty() {
        runs.push(InlineRun::plain(line))
      }
      tokenized.push(runs)
    }
  }
  let mut any_focus = false
  let lines : Array[CodeLine] = []
  for idx in win_start..<=win_end {
    let is_target = idx >= ts && idx <= te
    let base = if tokenized.length() > idx - win_start {
      tokenized[idx - win_start]
    } else {
      [InlineRun::plain(raw_lines[idx])]
    }
    let (runs, matched, _) = apply_focus_to_runs(
      base,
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
  Ok({
    inner: Code(
      lines~,
      location=Some(LineLocation(start=ts + 1, end=te + 1)),
      truncated=win_end < te,
      focus_matched=any_focus,
    ),
  })
}

///|
fn parse_csv_row(line : String, delimiter : Char) -> Array[String] {
  let chars = line.to_array()
  let cells : Array[String] = []
  let cur = StringBuilder()
  let mut quoted = false
  let mut i = 0
  let n = chars.length()
  while i < n {
    let ch = chars[i]
    if quoted {
      if ch == '"' && i + 1 < n && chars[i + 1] == '"' {
        cur.write_char('"')
        i += 2
      } else if ch == '"' {
        quoted = false
        i += 1
      } else {
        cur.write_char(ch)
        i += 1
      }
    } else if ch == '"' && cur.is_empty() {
      quoted = true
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
/// Extract a bounded CSV/TSV slice via shared `slice_sheet`, parsing ONLY row 1
/// and the anchored window rows rather than all lines of large files.
fn extract_csv(
  text : String,
  excerpt : @workspace_file_ref.FileExcerptRef,
  delimiter~ : Char = ',',
) -> Result[ExcerptContent, String] {
  let norm = normalize_newlines(text)
  let raw_lines = norm.split("\n").map(v => v.to_owned()).collect()
  while !raw_lines.is_empty() &&
        raw_lines[raw_lines.length() - 1].trim().is_empty() {
    ignore(raw_lines.pop())
  }
  guard !raw_lines.is_empty() else { return Err("CSV is empty") }
  let max_r = raw_lines.length()
  let ctx = excerpt.context.unwrap_or(1).clamp(min=0, max=4)
  let (r1, r2, explicit_cols) = match parse_anchor(excerpt) {
    Some(Lines(start~, end~)) => (start, end, None)
    Some(SheetRange(r1~, c1~, r2~, c2~, ..)) => (r1, r2, Some((c1, c2)))
    None if !has_explicit_bounds(excerpt) => (1, max_r.min(6), None)
    _ => return Err("Invalid CSV range")
  }
  guard r1 >= 1 && r1 <= max_r else { return Err("CSV location out of range") }
  let sr2 = r2.min(max_r)
  let win_lo = (r1 - ctx).max(1)
  let win_hi = (r1 + MaxSheetRows - 1 + ctx).min(max_r)
  let parsed_rows : Map[Int32, Array[String]] = Map([])
  let mut max_c = 1
  let load_row = (r : Int32) => {
    if r < 1 || r > max_r {
      return
    }
    if !parsed_rows.contains(r) {
      let row = parse_csv_row(raw_lines[r - 1], delimiter)
      if row.length() > max_c {
        max_c = row.length()
      }
      parsed_rows[r] = row
    }
  }
  load_row(1)
  for r in win_lo..<=win_hi {
    load_row(r)
  }
  let (c1, c2) = match explicit_cols {
    Some((a, b)) => {
      guard a >= 1 && a <= max_c else { return Err("CSV column out of range") }
      (a, b.min(max_c))
    }
    None => (1, max_c)
  }
  Ok(
    slice_sheet(
      max_r,
      max_c,
      r1,
      c1,
      sr2,
      c2,
      ctx,
      excerpt.focus,
      sheet_name=None,
      location=initial_location(excerpt),
      cell_at=(r, c) => {
        match parsed_rows.get(r) {
          Some(row) if c >= 1 && c <= row.length() => row[c - 1]
          _ => ""
        }
      },
    ),
  )
}

///|
fn cmark_inline_runs(
  inline : @cmark.Inline,
  bold~ : Bool = false,
  italic~ : Bool = false,
  strike~ : Bool = false,
  depth~ : Int32 = 0,
  out : Array[InlineRun],
) -> Unit {
  if depth >= MaxAstDepth {
    return
  }
  match inline {
    Text(t) if !t.v.is_empty() =>
      out.push(InlineRun::plain(t.v, bold~, italic~, strike~))
    CodeSpan(cs) if !cs.v.code().is_empty() =>
      out.push(
        InlineRun::plain(cs.v.code(), bold~, italic~, strike~, code=true),
      )
    Autolink(a) if !a.v.link.v.is_empty() =>
      out.push(InlineRun::plain(a.v.link.v, bold~, italic~, strike~))
    ExtMathSpan({ v, .. }) if !v.tex().is_empty() =>
      out.push(InlineRun::plain(v.tex(), bold~, italic~, strike~, code=true))
    StrongEmphasis(em) =>
      cmark_inline_runs(
        em.v.inline,
        bold=true,
        italic~,
        strike~,
        depth=depth + 1,
        out,
      )
    Emphasis(em) =>
      cmark_inline_runs(
        em.v.inline,
        bold~,
        italic=true,
        strike~,
        depth=depth + 1,
        out,
      )
    ExtStrikethrough(st) =>
      cmark_inline_runs(
        st.v.0,
        bold~,
        italic~,
        strike=true,
        depth=depth + 1,
        out,
      )
    Link(l) | Image(l) =>
      cmark_inline_runs(l.v.text, bold~, italic~, strike~, depth=depth + 1, out)
    Inlines(items) =>
      for item in items.v {
        cmark_inline_runs(item, bold~, italic~, strike~, depth=depth + 1, out)
      }
    Break(_) => out.push(InlineRun::plain(" "))
    _ => ()
  }
}

///|
fn collect_md_blocks(
  block : @cmark.Block,
  out : Array[(BlockKind, Int32, Int32)],
  depth~ : Int32 = 0,
) -> Unit {
  if depth >= MaxAstDepth {
    return
  }
  let loc = block.meta().loc
  let l1 = loc.first_line.0
  let l2 = loc.last_line.0
  match block {
    Blocks(items) =>
      for item in items.v.iter() {
        collect_md_blocks(item, out, depth=depth + 1)
      }
    Heading(h) => {
      let runs : Array[InlineRun] = []
      cmark_inline_runs(h.v.inline, runs)
      if !normalize_ws(flatten_runs(runs)).is_empty() {
        out.push((Heading(level=h.v.level, runs~), l1, l2))
      }
    }
    Paragraph(p) => {
      let runs : Array[InlineRun] = []
      cmark_inline_runs(p.v.inline, runs)
      if !normalize_ws(flatten_runs(runs)).is_empty() {
        out.push((Paragraph(runs~, bullet=None), l1, l2))
      }
    }
    BlockQuote(q) => {
      let inner : Array[(BlockKind, Int32, Int32)] = []
      collect_md_blocks(q.v.block, inner, depth=depth + 1)
      let text = inner.iter().map(t => t.0.plain_text()).collect().join(" ")
      if !text.is_empty() {
        out.push((Quote(runs=[InlineRun::plain(text)]), l1, l2))
      }
    }
    CodeBlock(cb) | ExtMathBlock(cb) => {
      let code = cb.v.code.iter().map(l => l.v).collect().join("\n")
      out.push((CodeSnippet(runs=[InlineRun::plain(code)]), l1, l2))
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
        let inner : Array[(BlockKind, Int32, Int32)] = []
        collect_md_blocks(item.v.block, inner, depth=depth + 1)
        for bi, pair in inner {
          match pair.0 {
            Paragraph(runs~, ..) if bi == 0 =>
              out.push((Paragraph(runs~, bullet=Some(marker)), pair.1, pair.2))
            other => out.push((other, pair.1, pair.2))
          }
        }
      }
    }
    ExtTable(tbl) => {
      let headers : Array[String] = []
      let rows : Array[(Int32, Array[String])] = []
      let mut row_ord = 0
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
        row_ord += 1
        if row_ord == 1 {
          headers.append(cells)
        } else {
          rows.push((row_ord, cells))
        }
      }
      if !headers.is_empty() || !rows.is_empty() {
        out.push(
          (
            DocTable(
              headers~,
              rows~,
              target_row=None,
              target_col=None,
              focus=None,
            ),
            l1,
            l2,
          ),
        )
      }
    }
    _ => ()
  }
}

///|
/// Extract a bounded Markdown AST excerpt using `@cmark` (`locs=true`),
/// `find_heading_section`, and `slice_doc_blocks`.
fn extract_markdown(
  text : String,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let doc = @cmark.Doc::from_string(
    text,
    strict=false,
    cjk_friendly=true,
    locs=true,
  )
  let collected : Array[(BlockKind, Int32, Int32)] = []
  collect_md_blocks(doc.block, collected)
  guard !collected.is_empty() else { return Err("Markdown document is empty") }
  let blocks = collected.map(t => t.0)
  let (ts, te) = match parse_anchor(excerpt) {
    Some(HeadingAnchor(query)) =>
      match find_heading_section(blocks, query) {
        Ok(pair) => pair
        Err(msg) => return Err(msg)
      }
    Some(BlockRange(start~, end~)) => {
      guard start <= blocks.length() else {
        return Err("Block b[\{start}] out of range")
      }
      let s = start - 1
      (s, (end - 1).clamp(min=s, max=blocks.length() - 1))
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
      guard first is Some(s) && last is Some(e) else {
        return Err("No Markdown content in lines \{start}–\{end}")
      }
      (s, e)
    }
    None if !has_explicit_bounds(excerpt) => (0, (blocks.length() - 1).min(2))
    _ => return Err("Unsupported Markdown excerpt location")
  }
  Ok(
    slice_doc_blocks(
      blocks,
      ts,
      te,
      excerpt.context.unwrap_or(1).clamp(min=0, max=4),
      excerpt.focus,
      location=initial_location(excerpt),
    ),
  )
}
