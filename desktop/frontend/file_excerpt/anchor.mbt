// Single structural anchor parser, deep-link builder (reusing `@uri.encode_component`
// and `@mbtexcel.cell_name_to_coordinates`), and locale-aware user-facing labels.
// Internal AST indices (`p[k]`, `shape[k]`, `b[k]`, `t[k]`) are never exposed in
// user-facing headers.

///|
fn[T] alt(first : T?, fallback : () -> T?) -> T? {
  match first {
    Some(_) => first
    None => fallback()
  }
}

///|
priv enum Anchor {
  DocxParagraph(start~ : Int32, end~ : Int32)
  DocxTable(table~ : Int32, row~ : Int32?, col~ : Int32?)
  HeadingAnchor(String)
  SheetRange(
    sheet~ : String?,
    r1~ : Int32,
    c1~ : Int32,
    r2~ : Int32,
    c2~ : Int32,
    range_ref~ : String,
  )
  Slide(slide~ : Int32, shape_start~ : Int32?, shape_end~ : Int32?)
  PdfPage(page~ : Int32, block_start~ : Int32?, block_end~ : Int32?)
  Lines(start~ : Int32, end~ : Int32)
  BlockRange(start~ : Int32, end~ : Int32)
}

///|
/// Structured user-facing location shown next to the filename in excerpt headers.
#derive(Eq, Debug)
pub(all) enum ExcerptLocation {
  SheetLocation(sheet~ : String?, range~ : String)
  SlideLocation(page~ : Int32, total~ : Int32?)
  PdfLocation(page~ : Int32, total~ : Int32?)
  LineLocation(start~ : Int32, end~ : Int32)
}

///|
fn parse_pos_int(raw : StringView) -> Int32? {
  let t = raw.trim()
  guard !t.is_empty() else { return None }
  for ch in t {
    if ch < '0' || ch > '9' {
      return None
    }
  }
  let n = @string.parse_int(t) catch { _ => return None }
  if n > 0 {
    Some(n)
  } else {
    None
  }
}

///|
fn parse_idx(raw : StringView, prefix : String) -> Int32? {
  let low = raw.trim().to_owned().to_lower()
  guard low.strip_prefix("\{prefix}[") is Some(rest) &&
    rest.strip_suffix("]") is Some(inner) else {
    return None
  }
  parse_pos_int(inner)
}

///|
fn parse_line_num(raw : StringView) -> Int32? {
  let t = raw.trim()
  let d = alt(t.strip_prefix("L"), () => t.strip_prefix("l")).unwrap_or(t)
  parse_pos_int(d)
}

///|
fn parse_lines(start : String, end : String?) -> Anchor? {
  let s = start.trim()
  let (l1, l2) = match s.split_once("-") {
    Some((a, b)) => {
      guard end is None else { return None }
      match (parse_line_num(a), parse_line_num(b)) {
        (Some(n1), Some(n2)) if n2 >= n1 => (n1, n2)
        _ => return None
      }
    }
    None =>
      match parse_line_num(s) {
        Some(n1) =>
          match end {
            None => (n1, n1)
            Some(e) =>
              match parse_line_num(e.clamped_view()) {
                Some(n2) if n2 >= n1 => (n1, n2)
                _ => return None
              }
          }
        None => return None
      }
  }
  Some(Lines(start=l1, end=l2))
}

///|
fn parse_sheet_prefix(raw : String) -> (String?, String) {
  match raw.rev_split_once("!") {
    Some((raw_sheet, r)) => {
      let t = raw_sheet.trim()
      let name = if t.length() >= 2 && t.has_prefix("'") && t.has_suffix("'") {
        t[1:t.length() - 1].to_owned().replace_all(old="''", new="'")
      } else {
        t.to_owned()
      }
      (if name.is_empty() { None } else { Some(name) }, r.trim().to_owned())
    }
    None => (None, raw.trim().to_owned())
  }
}

///|
fn canonical_cell_ref(col : Int32, row : Int32) -> String? {
  let name = @mbtexcel.column_number_to_name(col) catch { _ => return None }
  Some("\{name}\{row}")
}

///|
fn parse_sheet(
  start : String,
  end : String?,
  allow_sheet_name~ : Bool = true,
) -> Anchor? {
  let (sheet, ref_part) = parse_sheet_prefix(start)
  guard allow_sheet_name || sheet is None else { return None }
  let (a, b) = match ref_part.split_once(":") {
    Some((l, r)) => {
      guard end is None else { return None }
      (l.trim().to_owned(), r.trim().to_owned())
    }
    None =>
      match end {
        Some(e) => {
          let (end_sheet, end_ref) = parse_sheet_prefix(e)
          guard allow_sheet_name || end_sheet is None else { return None }
          if end_sheet is Some(es) {
            match sheet {
              Some(ss) if ss.to_lower() == es.to_lower() => ()
              _ => return None
            }
          }
          (ref_part, end_ref)
        }
        None => (ref_part, ref_part)
      }
  }
  let (c1, r1) = @mbtexcel.cell_name_to_coordinates(a.to_upper()) catch {
    _ => return None
  }
  let (c2, r2) = @mbtexcel.cell_name_to_coordinates(b.to_upper()) catch {
    _ => return None
  }
  guard r1 > 0 && c1 > 0 && r1 <= r2 && c1 <= c2 else { return None }
  guard canonical_cell_ref(c1, r1) is Some(u1) &&
    canonical_cell_ref(c2, r2) is Some(u2) else {
    return None
  }
  Some(
    SheetRange(
      sheet~,
      r1~,
      c1~,
      r2~,
      c2~,
      range_ref=if u1 == u2 { u1 } else { "\{u1}:\{u2}" },
    ),
  )
}

///|
fn parse_slide_num(sp : StringView) -> Int32? {
  alt(
    alt(parse_idx(sp, "slide"), () => {
      sp.strip_prefix("slide:").bind(parse_pos_int)
    }),
    () => sp.strip_prefix("slide=").bind(parse_pos_int),
  )
}

///|
fn parse_pdf_page_num(pp : StringView) -> Int32? {
  alt(
    alt(
      alt(parse_idx(pp, "page"), () => {
        pp.strip_prefix("page:").bind(parse_pos_int)
      }),
      () => pp.strip_prefix("page=").bind(parse_pos_int),
    ),
    () => {
      match pp.strip_prefix("p") {
        Some(r) if !r.has_prefix("[") => parse_pos_int(r)
        _ => None
      }
    },
  )
}

///|
fn parse_anchor(excerpt : @workspace_file_ref.FileExcerptRef) -> Anchor? {
  guard excerpt.start is Some(raw) else { return None }
  let ext = excerpt.file.extension.unwrap_or("").to_lower()
  if ext is ("png" | "jpg" | "jpeg" | "webp" | "gif") {
    return None
  }
  if ext == "docx" {
    let clean = (s : String) => {
      s.trim().strip_prefix("/docx/body/").unwrap_or(s.trim()).to_owned()
    }
    let s = clean(raw)
    if s.strip_prefix("heading:") is Some(h) && !h.trim().is_empty() {
      guard excerpt.end is None else { return None }
      return Some(HeadingAnchor(h.trim().to_owned()))
    }
    if parse_idx(s, "p") is Some(p1) {
      let p2 = match excerpt.end {
        None => p1
        Some(e) =>
          match parse_idx(clean(e), "p") {
            Some(n) if n >= p1 => n
            _ => return None
          }
      }
      return Some(DocxParagraph(start=p1, end=p2))
    }
    if parse_idx(s, "b") is Some(b1) {
      let b2 = match excerpt.end {
        None => b1
        Some(e) =>
          match parse_idx(clean(e), "b") {
            Some(n) if n >= b1 => n
            _ => return None
          }
      }
      return Some(BlockRange(start=b1, end=b2))
    }
    guard excerpt.end is None else { return None }
    let segs = s.split("/").map(v => v.trim().to_owned()).collect()
    guard !segs.is_empty() &&
      segs.length() <= 3 &&
      parse_idx(segs[0], "t") is Some(table) else {
      return None
    }
    let row = if segs.length() >= 2 {
      guard parse_idx(segs[1], "r") is Some(r) else { return None }
      Some(r)
    } else {
      None
    }
    let col = if segs.length() == 3 {
      guard parse_idx(segs[2], "c") is Some(c) else { return None }
      Some(c)
    } else {
      None
    }
    return Some(DocxTable(table~, row~, col~))
  }
  if ext == "xlsx" {
    return parse_sheet(raw, excerpt.end, allow_sheet_name=true)
  }
  if ext is ("csv" | "tsv") {
    return alt(parse_lines(raw, excerpt.end), () => {
      parse_sheet(raw, excerpt.end, allow_sheet_name=false)
    })
  }
  if ext == "pptx" {
    let (sp, sh) = match raw.split_once("/") {
      Some((a, b)) => (a.trim(), Some(b.trim()))
      None => (raw.trim(), None)
    }
    guard parse_slide_num(sp) is Some(n) else { return None }
    let parse_shape = (t : StringView) => {
      alt(parse_idx(t, "shape"), () => parse_idx(t, "s"))
    }
    let shape_start = match sh {
      None => None
      Some(s) =>
        match parse_shape(s) {
          Some(k) => Some(k)
          None => return None
        }
    }
    let shape_end = match excerpt.end {
      None => None
      Some(e) => {
        let tail = match e.trim().split_once("/") {
          Some((ep, es)) => {
            guard parse_slide_num(ep.trim()) == Some(n) else { return None }
            es.trim()
          }
          None => e.trim()
        }
        guard shape_start is Some(s) && parse_shape(tail) is Some(k) && k >= s else {
          return None
        }
        Some(k)
      }
    }
    return Some(Slide(slide=n, shape_start~, shape_end~))
  }
  if ext == "pdf" {
    let (pp, bp) = match raw.split_once("/") {
      Some((a, b)) => (a.trim(), Some(b.trim()))
      None => (raw.trim(), None)
    }
    guard parse_pdf_page_num(pp) is Some(n) else { return None }
    let parse_block = (t : StringView) => {
      alt(alt(parse_idx(t, "b"), () => parse_idx(t, "block")), () => {
        parse_idx(t, "p")
      })
    }
    let block_start = match bp {
      None => None
      Some(b) =>
        match parse_block(b) {
          Some(k) => Some(k)
          None => return None
        }
    }
    let block_end = match excerpt.end {
      None => None
      Some(e) => {
        let tail = match e.trim().split_once("/") {
          Some((ep, eb)) => {
            guard parse_pdf_page_num(ep.trim()) == Some(n) else { return None }
            eb.trim()
          }
          None => e.trim()
        }
        guard block_start is Some(s) && parse_block(tail) is Some(k) && k >= s else {
          return None
        }
        Some(k)
      }
    }
    return Some(PdfPage(page=n, block_start~, block_end~))
  }
  if ext is ("md" | "markdown" | "mdx") {
    let t = raw.trim()
    if t.strip_prefix("heading:") is Some(h) && !h.trim().is_empty() {
      guard excerpt.end is None else { return None }
      return Some(HeadingAnchor(h.trim().to_owned()))
    }
    match alt(parse_idx(t, "p"), () => parse_idx(t, "b")) {
      Some(b1) => {
        let b2 = match excerpt.end {
          None => b1
          Some(e) =>
            match alt(parse_idx(e, "p"), () => parse_idx(e, "b")) {
              Some(n) if n >= b1 => n
              _ => return None
            }
        }
        return Some(BlockRange(start=b1, end=b2))
      }
      None => return parse_lines(raw, excerpt.end)
    }
  }
  parse_lines(raw, excerpt.end)
}

///|
fn has_explicit_bounds(excerpt : @workspace_file_ref.FileExcerptRef) -> Bool {
  excerpt.start is Some(_) || excerpt.end is Some(_)
}

///|
/// Deep-link destination understood by `open_file` / `office_location`.
/// Uses extracted `content` when available (canonical XLSX worksheet name and
/// resolved DOCX paragraph ordinal for heading anchors).
pub fn open_target(
  excerpt : @workspace_file_ref.FileExcerptRef,
  content? : ExcerptContent,
) -> String {
  let path = excerpt.file.path
  let ext = excerpt.file.extension.unwrap_or("").to_lower()
  if content is Some(c) {
    match c.inner {
      Sheet(location=Some(SheetLocation(sheet=Some(sheet), range~)), ..) if ext ==
        "xlsx" =>
        return "\{path}#sheet=\{@uri.encode_component(sheet)}&range=\{@uri.encode_component(range)}"
      Document(open_override=Some(selector), ..) if ext == "docx" =>
        return "\{path}#paragraph=\{@uri.encode_component(selector)}"
      _ => ()
    }
  }
  match parse_anchor(excerpt) {
    Some(DocxParagraph(start~, ..)) =>
      "\{path}#paragraph=\{@uri.encode_component("/docx/body/p[\{start}]")}"
    // `office-viewer` emits paragraph selectors only; open the document cleanly
    // rather than triggering an unavailable-citation banner for table anchors.
    Some(DocxTable(..)) => path
    Some(HeadingAnchor(title)) if ext == "docx" =>
      "\{path}#heading=\{@uri.encode_component(title)}"
    Some(SheetRange(sheet=Some(sheet), range_ref~, ..)) if ext == "xlsx" =>
      "\{path}#sheet=\{@uri.encode_component(sheet)}&range=\{@uri.encode_component(range_ref)}"
    Some(Slide(slide~, ..)) => "\{path}#slide=\{slide}"
    Some(PdfPage(page~, ..)) => "\{path}#page=\{page}"
    // Frontend and backend openers accept `#L{line}` (not `#L{start}-L{end}`).
    Some(Lines(start~, ..)) => "\{path}#L\{start}"
    _ => path
  }
}

///|
/// Initial user-facing location derived from the fence anchor before file load.
/// Returns `None` for internal AST selectors (`p[k]`, `b[k]`, `t[k]`) and
/// headings (already displayed in bold inside the excerpt body).
pub fn initial_location(
  excerpt : @workspace_file_ref.FileExcerptRef,
) -> ExcerptLocation? {
  match parse_anchor(excerpt) {
    Some(SheetRange(sheet~, range_ref~, ..)) =>
      Some(SheetLocation(sheet~, range=range_ref))
    Some(Slide(slide~, ..)) => Some(SlideLocation(page=slide, total=None))
    Some(PdfPage(page~, ..)) => Some(PdfLocation(page~, total=None))
    Some(Lines(start~, end~)) => Some(LineLocation(start~, end~))
    _ => None
  }
}

///|
/// Format a structured `ExcerptLocation` into a concise, localized label.
pub fn format_location(locale : @i18n.Locale, loc : ExcerptLocation) -> String {
  match loc {
    SheetLocation(sheet=Some(s), range~) => "\{s}!\{range}"
    SheetLocation(sheet=None, range~) => range
    SlideLocation(page~, total~) => {
      let span = match total {
        Some(n) => "\{page}/\{n}"
        None => page.to_string()
      }
      match locale {
        SimplifiedChinese => "第 \{span} 页"
        TraditionalChinese => "第 \{span} 頁"
        Japanese => "スライド \{span}"
        English => "Slide \{span}"
        Spanish => "Diapositiva \{span}"
      }
    }
    PdfLocation(page~, total~) => {
      let span = match total {
        Some(n) => "\{page}/\{n}"
        None => page.to_string()
      }
      match locale {
        SimplifiedChinese => "第 \{span} 页"
        TraditionalChinese => "第 \{span} 頁"
        Japanese => "\{span} ページ"
        English => "Page \{span}"
        Spanish => "Página \{span}"
      }
    }
    LineLocation(start~, end~) =>
      if end > start {
        match locale {
          SimplifiedChinese | TraditionalChinese => "第 \{start}–\{end} 行"
          Japanese => "\{start}–\{end} 行目"
          English => "Lines \{start}–\{end}"
          Spanish => "Líneas \{start}–\{end}"
        }
      } else {
        match locale {
          SimplifiedChinese | TraditionalChinese => "第 \{start} 行"
          Japanese => "\{start} 行目"
          English => "Line \{start}"
          Spanish => "Línea \{start}"
        }
      }
  }
}
