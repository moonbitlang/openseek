// Markdown AST (`@cmark`), CSV/TSV table, and Code/Text line-based excerpt
// extractors with Option B focus matching and bounded output.

///|
fn parse_line_anchor(raw : String) -> (Int32, Int32)? {
  let trimmed = raw.trim().to_owned()
  let parse_one = (part : StringView) => {
    let p = part.trim()
    let digits = match p.strip_prefix("L") {
      Some(rest) => rest
      None =>
        match p.strip_prefix("l") {
          Some(rest) => rest
          None => p
        }
    }
    parse_pos_int(digits)
  }
  if trimmed.split_once("..") is Some((a, b)) {
    guard parse_one(a) is Some(s) && parse_one(b) is Some(e) else {
      return None
    }
    return Some((if s <= e { s } else { e }, if s <= e { e } else { s }))
  }
  if trimmed.split_once("-") is Some((a, b)) {
    guard parse_one(a) is Some(s) && parse_one(b) is Some(e) else {
      return None
    }
    return Some((if s <= e { s } else { e }, if s <= e { e } else { s }))
  }
  parse_one(trimmed).map(n => (n, n))
}

///|
fn code_tokenizer_for_file(
  file : @workspace_file_ref.WorkspaceFileRef,
) -> @highlight.Tokenizer? {
  let name = ascii_lower(file.name)
  let lang = if name == "moon.pkg" || name == "moon.mod" || name == "moon.work" {
    "moon_config"
  } else {
    match file.extension {
      Some("mbt" | "mbtx" | "mbti") => "moonbit"
      Some("js" | "mjs" | "cjs") => "javascript"
      Some("jsx") => "jsx"
      Some("ts" | "mts" | "cts") => "typescript"
      Some("tsx") => "tsx"
      Some("json" | "jsonl") => "json"
      Some("py") => "python"
      Some("rs") => "rust"
      Some("go") => "go"
      Some("css" | "scss") => "css"
      Some("html" | "htm") => "html"
      Some("xml" | "svg") => "xml"
      Some("yaml" | "yml") => "yaml"
      Some("toml") => "toml"
      Some("sql") => "sql"
      Some("sh" | "bash" | "zsh") => "shell"
      Some("c" | "h") => "c"
      Some("cc" | "cpp" | "cxx" | "hpp") => "cpp"
      Some("java") => "java"
      Some("rb") => "ruby"
      _ => return None
    }
  }
  @syntax_languages.create_tokenizer(lang)
}

///|
/// Tokenize lines `0..win_end` so multiline lexer state flows accurately into
/// the visible `[win_start..=win_end]` window (1-based inclusive), inflating
/// token runs only for kept lines.
fn tokenize_code_window(
  raw_lines : Array[String],
  file : @workspace_file_ref.WorkspaceFileRef,
  win_start : Int32,
  win_end : Int32,
) -> Map[Int32, Array[InlineRun]] {
  let out : Map[Int32, Array[InlineRun]] = Map([])
  guard code_tokenizer_for_file(file) is Some(tokenizer) else { return out }
  let line_views = raw_lines.map(line => line[:])
  let current = Ref(0)
  let sink = @highlight.TokenSink::new(Repair, next_line=k => {
    if k < 1 || k >= line_views.length() - current.val {
      None
    } else {
      Some(line_views[current.val + k])
    }
  })
  let mut state = tokenizer.initial
  let limit = if win_end < line_views.length() {
    win_end
  } else {
    line_views.length()
  }
  for idx in 0..<limit {
    current.val = idx
    sink.clear()
    state = tokenizer.tokenize_line(line_views[idx], state, sink)
    let line_no = idx + 1
    if line_no < win_start {
      continue
    }
    let line = raw_lines[idx]
    let tokens = @model.line_tokens_from_engine_tokens(
      line,
      sink.tokens(),
      @services.language_id_codec,
    ).inflate()
    let runs : Array[InlineRun] = []
    let mut offset = 0
    for token_index in 0..<tokens.get_count() {
      let end_offset = tokens.get_end_offset(token_index)
      if offset < end_offset && end_offset <= line.length() {
        let cls = tokens.get_class_name(token_index)
        runs.push({
          text: line.exact_view(start=offset, end=end_offset).to_owned(),
          bold: false,
          italic: false,
          underline: false,
          strike: false,
          code: false,
          highlight: false,
          syntax_class: if cls.is_empty() {
            None
          } else {
            Some(cls)
          },
        })
      }
      offset = end_offset
    }
    if runs.is_empty() && !line.is_empty() {
      runs.push(InlineRun::plain(line))
    }
    out[line_no] = runs
  }
  out
}

///|
/// Extract a bounded numbered code / plain-text excerpt with surrounding
/// context lines and Option B inline focus highlighting.
pub fn extract_code(
  content : String,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let raw_lines = content
    .split("\n")
    .map(line => line.trim_end(chars="\r").to_owned())
    .collect()
  let line_count = raw_lines.length()
  guard line_count > 0 else { return Err("File is empty") }
  let ctx = excerpt.context.unwrap_or(2).clamp(min=0, max=4)
  let mut target_start = 1
  let mut target_end = 1
  match excerpt.start {
    Some(raw_start) => {
      guard parse_line_anchor(raw_start) is Some((s, e_init)) else {
        return Err("Unsupported line anchor: \{raw_start}")
      }
      target_start = s.clamp(min=1, max=line_count)
      target_end = e_init.clamp(min=target_start, max=line_count)
      if excerpt.end is Some(raw_end) &&
        parse_line_anchor(raw_end) is Some((_, e2)) {
        target_end = e2.clamp(min=target_start, max=line_count)
      }
    }
    None => {
      let mut found : Int32? = None
      if excerpt.focus is Some(spec) {
        for idx, line in raw_lines {
          if match_focus_span(line, spec) is Some(_) {
            found = Some(idx + 1)
            break
          }
        }
      }
      match found {
        Some(line_no) => {
          target_start = line_no
          target_end = line_no
        }
        None => {
          target_start = 1
          target_end = if line_count < 8 { line_count } else { 8 }
        }
      }
    }
  }

  let mut win_start = if target_start > ctx { target_start - ctx } else { 1 }
  let mut win_end = if target_end + ctx <= line_count {
    target_end + ctx
  } else {
    line_count
  }
  let mut truncated = false
  if win_end - win_start + 1 > MaxCodeLines {
    win_start = if target_start > 1 { target_start - 1 } else { 1 }
    win_end = (win_start + MaxCodeLines - 1).clamp(
      min=win_start,
      max=line_count,
    )
    truncated = true
  }

  let mut any_focus_matched = false
  if excerpt.focus is Some(spec) {
    for line_no in target_start..<=target_end {
      if match_focus_span(raw_lines[line_no - 1], spec) is Some(_) {
        any_focus_matched = true
        break
      }
    }
  }

  let tokenized = tokenize_code_window(
    raw_lines,
    excerpt.file,
    win_start,
    win_end,
  )
  let out_lines : Array[CodeLine] = []
  for line_no in win_start..<=win_end {
    let text = raw_lines[line_no - 1]
    let is_target = line_no >= target_start && line_no <= target_end
    let active_focus = if is_target && any_focus_matched {
      excerpt.focus
    } else {
      None
    }
    let base_runs = tokenized.get(line_no).unwrap_or([InlineRun::plain(text)])
    let (runs, matched, clipped) = apply_focus_to_runs(
      base_runs,
      active_focus,
      max_chars=MaxCodeLineChars,
    )
    if clipped {
      truncated = true
    }
    out_lines.push({
      number: line_no,
      runs,
      target: is_target,
      has_focus: matched,
    })
  }
  let loc = if target_start == target_end {
    "L\{target_start}"
  } else {
    "L\{target_start}–L\{target_end}"
  }
  Ok(
    Code(
      language=excerpt.file.extension.unwrap_or(""),
      lines=out_lines,
      resolved_location=Some(loc),
      truncated~,
      focus_matched=any_focus_matched,
    ),
  )
}

///|
fn parse_delimited_row(line : String, delimiter : Char) -> Array[String] {
  let cells : Array[String] = []
  let buf = StringBuilder()
  let chars = line.to_array()
  let mut i = 0
  let mut in_quotes = false
  while i < chars.length() {
    let ch = chars[i]
    if in_quotes {
      if ch == '"' {
        if i + 1 < chars.length() && chars[i + 1] == '"' {
          buf.write_char('"')
          i += 2
          continue
        }
        in_quotes = false
      } else {
        buf.write_char(ch)
      }
    } else if ch == '"' && buf.is_empty() {
      in_quotes = true
    } else if ch == delimiter {
      cells.push(buf.to_string().trim().to_owned())
      buf.reset()
    } else {
      buf.write_char(ch)
    }
    i += 1
  }
  cells.push(buf.to_string().trim().to_owned())
  cells
}

///|
/// Extract a bounded table excerpt from CSV or TSV text.
pub fn extract_csv(
  content : String,
  excerpt : @workspace_file_ref.FileExcerptRef,
  delimiter~ : Char = ',',
) -> Result[ExcerptContent, String] {
  let rows_raw : Array[Array[String]] = []
  for raw_line in content.split("\n") {
    let line = raw_line.trim_end(chars="\r").to_owned()
    if line.is_empty() {
      continue
    }
    rows_raw.push(parse_delimited_row(line, delimiter))
    if rows_raw.length() >= 2000 {
      break
    }
  }
  guard !rows_raw.is_empty() else { return Err("CSV file is empty") }
  let total_rows = rows_raw.length()
  let mut max_cols = 1
  for row in rows_raw {
    if row.length() > max_cols {
      max_cols = row.length()
    }
  }
  let ctx = excerpt.context.unwrap_or(2).clamp(min=0, max=4)
  let (r1, c1, r2, c2) = match excerpt.start {
    Some(raw) =>
      match parse_line_anchor(raw) {
        Some((s, e_init)) => {
          let e = match excerpt.end.bind(parse_line_anchor) {
            Some((_, e2)) => e2
            None => e_init
          }
          (
            s.clamp(min=1, max=total_rows),
            1,
            e.clamp(min=1, max=total_rows),
            if max_cols > MaxSheetCols {
              MaxSheetCols
            } else {
              max_cols
            },
          )
        }
        None =>
          match parse_xlsx_target(Some(raw), excerpt.end) {
            Some((_, a, b, c, d)) =>
              (
                a.clamp(min=1, max=total_rows),
                b.clamp(min=1, max=max_cols),
                c.clamp(min=1, max=total_rows),
                d.clamp(min=1, max=max_cols),
              )
            None =>
              if parse_indexed_token(raw, "r") is Some(r) {
                let rr = r.clamp(min=1, max=total_rows)
                (
                  rr,
                  1,
                  rr,
                  if max_cols > MaxSheetCols {
                    MaxSheetCols
                  } else {
                    max_cols
                  },
                )
              } else {
                return Err("Unsupported CSV anchor: \{raw}")
              }
          }
      }
    None =>
      (
        1,
        1,
        if total_rows < 6 {
          total_rows
        } else {
          6
        },
        if max_cols > MaxSheetCols {
          MaxSheetCols
        } else {
          max_cols
        },
      )
  }
  let mut win_r1 = if r1 > ctx { r1 - ctx } else { 1 }
  let mut win_r2 = (r2 + ctx).clamp(min=r2, max=total_rows)
  let mut truncated = false
  if win_r2 - win_r1 + 1 > MaxSheetRows {
    win_r1 = if r1 > 1 { r1 - 1 } else { 1 }
    win_r2 = (win_r1 + MaxSheetRows - 1).clamp(min=win_r1, max=total_rows)
    truncated = true
  }
  let win_c1 = c1
  let win_c2 = if c2 - c1 + 1 > MaxSheetCols {
    truncated = true
    c1 + MaxSheetCols - 1
  } else if max_cols <= MaxSheetCols {
    max_cols
  } else {
    c2
  }
  let col_headers : Array[String] = []
  for c in win_c1..<=win_c2 {
    col_headers.push(excel_col_name(c))
  }
  let mut any_focus_matched = false
  if excerpt.focus is Some(spec) {
    for r in r1..<=r2 {
      let row = rows_raw[r - 1]
      for c in c1..<=c2 {
        let text = row.get(c - 1).unwrap_or("")
        if match_focus_span(text, spec) is Some(_) {
          any_focus_matched = true
          break
        }
      }
      if any_focus_matched {
        break
      }
    }
  }
  let make_row = (row_num : Int32, is_header : Bool, ellipsis_before : Bool) => {
    let raw = rows_raw[row_num - 1]
    let cells : Array[SheetCell] = []
    for c in win_c1..<=win_c2 {
      let text = raw.get(c - 1).unwrap_or("")
      let is_target = row_num >= r1 && row_num <= r2 && c >= c1 && c <= c2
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
        numeric: false,
      })
    }
    ({ row_number: row_num, is_header, cells, ellipsis_before, } : SheetRow)
  }
  let rows : Array[SheetRow] = []
  if win_r1 > 1 {
    rows.push(make_row(1, true, false))
  }
  for r in win_r1..<=win_r2 {
    rows.push(make_row(r, r == 1, r == win_r1 && win_r1 > 2))
  }
  let loc = if r1 == r2 { "L\{r1}" } else { "L\{r1}–L\{r2}" }
  Ok(
    Sheet(
      sheet_name=None,
      col_headers~,
      rows~,
      resolved_location=Some(loc),
      truncated~,
      focus_matched=any_focus_matched,
    ),
  )
}

///|
priv struct MdAstBlock {
  first_line : Int32
  last_line : Int32
  kind : MdBlockKind
}

///|
priv enum MdBlockKind {
  MdHeading(level~ : Int32, runs~ : Array[InlineRun])
  MdParagraph(runs~ : Array[InlineRun], bullet~ : String?)
  MdQuote(runs~ : Array[InlineRun])
  MdCode(language~ : String, code~ : String)
  MdTable(headers~ : Array[String], rows~ : Array[Array[String]])
}

///|
fn MdAstBlock::plain_text(self : MdAstBlock) -> String {
  match self.kind {
    MdHeading(runs~, ..) | MdParagraph(runs~, ..) | MdQuote(runs~) =>
      flatten_runs_text(runs)
    MdCode(code~, ..) => code
    MdTable(headers~, rows~) => {
      let parts = [headers.join(" ")]
      for r in rows {
        parts.push(r.join(" "))
      }
      parts.join("\n")
    }
  }
}

///|
fn cmark_inline_to_runs(
  inline : @cmark.Inline,
  out : Array[InlineRun],
  bold~ : Bool = false,
  italic~ : Bool = false,
  strike~ : Bool = false,
) -> Unit {
  match inline {
    Text(node) =>
      if !node.v.is_empty() {
        out.push({
          text: node.v,
          bold,
          italic,
          underline: false,
          strike,
          code: false,
          highlight: false,
          syntax_class: None,
        })
      }
    Inlines(node) =>
      for child in node.v.iter() {
        cmark_inline_to_runs(child, out, bold~, italic~, strike~)
      }
    Break(node) =>
      out.push(
        InlineRun::plain(
          match node.v.ty {
            Hard => "\n"
            Soft => " "
          },
        ),
      )
    CodeSpan(node) =>
      out.push({
        text: node.v.code(),
        bold,
        italic,
        underline: false,
        strike,
        code: true,
        highlight: false,
        syntax_class: None,
      })
    Emphasis(node) =>
      cmark_inline_to_runs(node.v.inline, out, bold~, italic=true, strike~)
    StrongEmphasis(node) =>
      cmark_inline_to_runs(node.v.inline, out, bold=true, italic~, strike~)
    ExtStrikethrough(node) =>
      cmark_inline_to_runs(node.v.0, out, bold~, italic~, strike=true)
    ExtMathSpan({ v, .. }) =>
      out.push({
        text: v.tex(),
        bold,
        italic,
        underline: false,
        strike,
        code: true,
        highlight: false,
        syntax_class: None,
      })
    Autolink(node) => out.push(InlineRun::plain(node.v.link.v))
    Link(node) =>
      cmark_inline_to_runs(node.v.text, out, bold~, italic~, strike~)
    Image(node) =>
      cmark_inline_to_runs(node.v.text, out, bold~, italic~, strike~)
    RawHtml(_) => ()
  }
}

///|
fn collect_md_blocks(block : @cmark.Block, out : Array[MdAstBlock]) -> Unit {
  let loc = block.meta().loc
  let first_line = loc.first_line.0
  let last_line = loc.last_line.0
  match block {
    BlankLine(_)
    | LinkRefDefinition(_)
    | ExtFootnoteDefinition(_)
    | ThematicBreak(_)
    | HtmlBlock(_) => ()
    Blocks(node) =>
      for child in node.v.iter() {
        collect_md_blocks(child, out)
      }
    Heading(node) => {
      let runs : Array[InlineRun] = []
      cmark_inline_to_runs(node.v.inline, runs)
      out.push({
        first_line,
        last_line,
        kind: MdHeading(level=node.v.level, runs~),
      })
    }
    Paragraph(node) => {
      let runs : Array[InlineRun] = []
      cmark_inline_to_runs(node.v.inline, runs)
      out.push({ first_line, last_line, kind: MdParagraph(runs~, bullet=None), })
    }
    BlockQuote(node) => {
      let inner : Array[MdAstBlock] = []
      collect_md_blocks(node.v.block, inner)
      let runs : Array[InlineRun] = []
      for idx, child in inner {
        if idx > 0 {
          runs.push(InlineRun::plain("\n"))
        }
        match child.kind {
          MdParagraph(runs=r, ..) | MdHeading(runs=r, ..) | MdQuote(runs=r) =>
            runs.append(r)
          MdCode(code~, ..) => runs.push(InlineRun::plain(code))
          MdTable(..) => runs.push(InlineRun::plain(child.plain_text()))
        }
      }
      if !runs.is_empty() {
        out.push({ first_line, last_line, kind: MdQuote(runs~), })
      }
    }
    List(node) => {
      let mut order = match node.v.ty {
        Ordered(start, _) => start
        Unordered(_) => 0
      }
      for item_node in node.v.items.iter() {
        let marker = match node.v.ty {
          Ordered(_, _) => {
            let m = "\{order}."
            order += 1
            m
          }
          Unordered(_) => "•"
        }
        let inner : Array[MdAstBlock] = []
        collect_md_blocks(item_node.v.block, inner)
        let runs : Array[InlineRun] = []
        for idx, child in inner {
          if idx > 0 {
            runs.push(InlineRun::plain(" "))
          }
          match child.kind {
            MdParagraph(runs=r, ..) | MdHeading(runs=r, ..) | MdQuote(runs=r) =>
              runs.append(r)
            _ => runs.push(InlineRun::plain(child.plain_text()))
          }
        }
        if !runs.is_empty() {
          let item_loc = item_node.meta.loc
          out.push({
            first_line: item_loc.first_line.0,
            last_line: item_loc.last_line.0,
            kind: MdParagraph(runs~, bullet=Some(marker)),
          })
        }
      }
    }
    CodeBlock(node) => {
      let code = node.v.code.iter().map(l => l.v).join("\n")
      let lang = match node.v.info_string {
        Some(info) =>
          match @cmark.CodeBlock::language_of_info_string(info.v) {
            Some((l, _)) => l
            None => ""
          }
        None => ""
      }
      out.push({ first_line, last_line, kind: MdCode(language=lang, code~), })
    }
    ExtMathBlock(node) => {
      let code = node.v.code.iter().map(l => l.v).join("\n")
      out.push({ first_line, last_line, kind: MdCode(language="math", code~), })
    }
    ExtTable(node) => {
      let mut headers : Array[String] = []
      let rows : Array[Array[String]] = []
      for pair in node.v.rows.iter() {
        match pair.0.v {
          Header(cells) =>
            headers = cells
              .iter()
              .map(cell => {
                let runs : Array[InlineRun] = []
                cmark_inline_to_runs(cell.0, runs)
                normalize_ws(flatten_runs_text(runs))
              })
              .collect()
          Data(cells) =>
            if rows.length() < MaxSheetRows {
              rows.push(
                cells
                .iter()
                .map(cell => {
                  let runs : Array[InlineRun] = []
                  cmark_inline_to_runs(cell.0, runs)
                  normalize_ws(flatten_runs_text(runs))
                })
                .collect(),
              )
            }
          Sep(_) => ()
        }
      }
      if !headers.is_empty() || !rows.is_empty() {
        out.push({ first_line, last_line, kind: MdTable(headers~, rows~), })
      }
    }
  }
}

///|
/// Extract a bounded Markdown AST excerpt using `@cmark` (`heading:...`,
/// `p[k]`/`b[k]`, or `Lstart-Lend` source lines) with Option B focus matching.
pub fn extract_markdown(
  content : String,
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> Result[ExcerptContent, String] {
  let doc = @cmark.Doc::from_string(content, strict=false, cjk_friendly=true)
  let blocks : Array[MdAstBlock] = []
  collect_md_blocks(doc.block, blocks)
  guard !blocks.is_empty() else { return extract_code(content, excerpt) }

  let ctx = excerpt.context.unwrap_or(1).clamp(min=0, max=4)
  let mut target_start = 0
  let mut target_end = 0
  let mut resolved_location = excerpt.location_label()

  let resolve_block_idx = (raw : String) => {
    let trimmed = raw.trim().to_owned()
    let parsed = match parse_indexed_token(trimmed, "p") {
      Some(n) => Some(n)
      None =>
        match parse_indexed_token(trimmed, "b") {
          Some(n) => Some(n)
          None => parse_indexed_token(trimmed, "block")
        }
    }
    if parsed is Some(n) {
      let idx = n - 1
      if idx >= 0 && idx < blocks.length() {
        return Some(idx)
      }
    }
    None
  }

  match excerpt.start {
    Some(raw_start) => {
      let trimmed = raw_start.trim().to_owned()
      let heading_query = match trimmed.strip_prefix("heading:") {
        Some(h) => Some(h)
        None => trimmed.strip_prefix("h:")
      }
      if heading_query is Some(h) {
        let wanted = ascii_lower(normalize_ws(h.to_owned()))
        let mut found : Int32? = None
        for idx, b in blocks {
          if b.kind is MdHeading(..) &&
            ascii_lower(normalize_ws(b.plain_text())) == wanted {
            found = Some(idx)
            break
          }
        }
        if found is None {
          for idx, b in blocks {
            if b.kind is MdHeading(..) &&
              ascii_lower(normalize_ws(b.plain_text())).contains(wanted) {
              found = Some(idx)
              break
            }
          }
        }
        guard found is Some(idx) else {
          return Err("Markdown heading not found: \{h}")
        }
        target_start = idx
        target_end = idx
        if excerpt.end is Some(raw_end) {
          if resolve_block_idx(raw_end) is Some(e_idx) && e_idx >= target_start {
            target_end = e_idx
          }
        } else {
          let mut added = 0
          let mut cursor = idx + 1
          while cursor < blocks.length() && added < 2 {
            if blocks[cursor].kind is MdHeading(..) {
              break
            }
            target_end = cursor
            added += 1
            cursor += 1
          }
        }
      } else if resolve_block_idx(trimmed) is Some(idx) {
        target_start = idx
        target_end = idx
        if excerpt.end is Some(raw_end) &&
          resolve_block_idx(raw_end) is Some(e_idx) &&
          e_idx >= target_start {
          target_end = e_idx
        }
      } else if parse_line_anchor(trimmed) is Some((l1, l2_init)) {
        let l2 = match excerpt.end.bind(parse_line_anchor) {
          Some((_, e2)) if e2 >= l1 => e2
          _ => l2_init
        }
        let mut first_hit : Int32? = None
        let mut last_hit : Int32? = None
        for idx, b in blocks {
          if b.last_line >= l1 && b.first_line <= l2 {
            if first_hit is None {
              first_hit = Some(idx)
            }
            last_hit = Some(idx)
          }
        }
        match (first_hit, last_hit) {
          (Some(a), Some(b)) => {
            target_start = a
            target_end = b
          }
          _ => return extract_code(content, excerpt)
        }
      } else {
        return Err("Unsupported Markdown location: \{raw_start}")
      }
    }
    None => {
      let mut found : Int32? = None
      if excerpt.focus is Some(spec) {
        for idx, b in blocks {
          if match_focus_span(b.plain_text(), spec) is Some(_) {
            found = Some(idx)
            break
          }
        }
      }
      match found {
        Some(idx) => {
          target_start = idx
          target_end = idx
          resolved_location = Some("b[\{idx + 1}]")
        }
        None => {
          target_start = 0
          target_end = if blocks.length() > 3 { 2 } else { blocks.length() - 1 }
        }
      }
    }
  }

  let win_start = if target_start > ctx { target_start - ctx } else { 0 }
  let win_end = if target_end + ctx < blocks.length() {
    target_end + ctx
  } else {
    blocks.length() - 1
  }

  let mut any_focus_matched = false
  if excerpt.focus is Some(spec) {
    for idx in target_start..<=target_end {
      if match_focus_span(blocks[idx].plain_text(), spec) is Some(_) {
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
    let active_focus = if is_target && any_focus_matched {
      excerpt.focus
    } else {
      None
    }
    let limit = if is_target { MaxParagraphChars } else { 220 }
    match blocks[idx].kind {
      MdHeading(level~, runs~) => {
        let (projected, matched, clipped) = apply_focus_to_runs(
          runs,
          active_focus,
          max_chars=limit,
        )
        if clipped {
          truncated = true
        }
        total_chars += flatten_runs_text(projected).length()
        out_blocks.push(
          Heading(level~, runs=projected, target=is_target, has_focus=matched),
        )
      }
      MdParagraph(runs~, bullet~) => {
        let (projected, matched, clipped) = apply_focus_to_runs(
          runs,
          active_focus,
          max_chars=limit,
        )
        if clipped {
          truncated = true
        }
        total_chars += flatten_runs_text(projected).length()
        out_blocks.push(
          Paragraph(
            runs=projected,
            bullet~,
            target=is_target,
            has_focus=matched,
          ),
        )
      }
      MdQuote(runs~) => {
        let (projected, matched, clipped) = apply_focus_to_runs(
          runs,
          active_focus,
          max_chars=limit,
        )
        if clipped {
          truncated = true
        }
        total_chars += flatten_runs_text(projected).length()
        out_blocks.push(
          Quote(runs=projected, target=is_target, has_focus=matched),
        )
      }
      MdCode(language~, code~) => {
        let clipped_code = if code.length() > 600 {
          truncated = true
          code.exact_view(end=safe_utf16_boundary(code, 600)).to_owned() +
          "\n…"
        } else {
          code
        }
        total_chars += clipped_code.length()
        out_blocks.push(
          CodeSnippet(
            language~,
            code=clipped_code,
            target=is_target,
            has_focus=false,
          ),
        )
      }
      MdTable(headers~, rows~) => {
        for cell in headers {
          total_chars += cell.length()
        }
        for row in rows {
          for cell in row {
            total_chars += cell.length()
          }
        }
        out_blocks.push(
          DocTable(
            headers~,
            rows~,
            target=is_target,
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
  Ok(
    Document(
      blocks=out_blocks,
      resolved_location~,
      truncated~,
      focus_matched=any_focus_matched,
    ),
  )
}
