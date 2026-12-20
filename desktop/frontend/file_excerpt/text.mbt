// Partial extractors for Code (`@syntax_languages`), CSV/TSV (shared
// `slice_sheet`), and Markdown (`@cmark` + shared `find_heading_section` /
// `slice_doc_blocks`).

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
  let (t1, t2) = match parse_anchor(excerpt) {
    Some(Lines(start~, end~)) => (start, end)
    _ => (1, total.min(10))
  }
  let ts = (t1 - 1).clamp(min=0, max=total - 1)
  let te = (t2 - 1).clamp(min=ts, max=total - 1)
  let ctx = excerpt.context.unwrap_or(2).clamp(min=0, max=4)
  let win_start = (ts - ctx).max(0)
  let win_end = (te + ctx).min(total - 1).min(win_start + MaxCodeLines - 1)
  let tokenized : Array[Array[InlineRun]] = []
  if code_tokenizer(excerpt.file) is Some(tokenizer) {
    let views = raw_lines.map(l => l[:])
    let cur = Ref(0)
    let sink = @highlight.TokenSink::new(Repair, next_line=k => {
      if k < 1 || k >= views.length() - cur.val {
        None
      } else {
        Some(views[cur.val + k])
      }
    })
    let mut state = tokenizer.initial
    for i in 0..<=win_end {
      cur.val = i
      sink.clear()
      state = tokenizer.tokenize_line(views[i], state, sink)
      if i < win_start {
        continue
      }
      let line = raw_lines[i]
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
  Ok(
    Code(
      lines~,
      location=Some(LineLocation(start=ts + 1, end=te + 1)),
      truncated=te - ts + 1 > MaxCodeLines,
      focus_matched=any_focus,
    ),
  )
}

///|
fn parse_csv_row(line : String, delimiter : Char) -> Array[String] {
  let cells : Array[String] = []
  let cur = StringBuilder()
  let mut quoted = false
  let mut i = 0
  let n = line.length()
  while i < n {
    let ch = line.code_unit_at(i).to_int().unsafe_to_char()
    if quoted {
      if ch == '"' && i + 1 < n && line.code_unit_at(i + 1) == '"' {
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
/// Extract a bounded CSV/TSV slice via shared `slice_sheet`.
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
  let max_c = parsed.iter().fold(init=1, (acc, r) => acc.max(r.length()))
  let (r1, c1, r2, c2) = match parse_anchor(excerpt) {
    Some(Lines(start~, end~)) => (start, 1, end, max_c)
    Some(SheetRange(r1~, c1~, r2~, c2~, ..)) => (r1, c1, r2, c2)
    _ => (1, 1, parsed.length().min(6), max_c)
  }
  Ok(
    slice_sheet(
      parsed.length(),
      max_c,
      r1,
      c1,
      r2,
      c2,
      excerpt.context.unwrap_or(1).clamp(min=0, max=4),
      excerpt.focus,
      sheet_name=None,
      location=initial_location(excerpt),
      cell_at=(r, c) => {
        let row = parsed[r - 1]
        if c - 1 < row.length() {
          row[c - 1]
        } else {
          ""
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
  out : Array[InlineRun],
) -> Unit {
  match inline {
    Text(t) if !t.v.is_empty() =>
      out.push(InlineRun::plain(t.v, bold~, italic~, strike~))
    CodeSpan(cs) if !cs.v.code().is_empty() =>
      out.push(
        InlineRun::plain(cs.v.code(), bold~, italic~, strike~, code=true),
      )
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
  out : Array[(BlockKind, Int32, Int32)],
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
      collect_md_blocks(q.v.block, inner)
      let text = inner.iter().map(t => t.0.plain_text()).collect().join(" ")
      if !text.is_empty() {
        out.push((Quote(runs=[InlineRun::plain(text)]), l1, l2))
      }
    }
    CodeBlock(cb) => {
      let code = cb.v.code.iter().map(l => l.v).collect().join("\n")
      out.push((CodeSnippet(code~), l1, l2))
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
        collect_md_blocks(item.v.block, inner)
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
          headers.append(cells)
        } else {
          rows.push(cells)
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
/// Extract a bounded Markdown AST excerpt using shared `find_heading_section`
/// and `slice_doc_blocks`.
pub fn extract_markdown(
  text : String,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let doc = @cmark.Doc::from_string(text, strict=false, cjk_friendly=true)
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
      let s = (start - 1).clamp(min=0, max=blocks.length() - 1)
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
      let s = first.unwrap_or(0)
      (s, last.unwrap_or(s))
    }
    _ => (0, (blocks.length() - 1).min(2))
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
