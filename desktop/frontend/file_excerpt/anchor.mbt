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
    Some((a, b)) =>
      match (parse_line_num(a), parse_line_num(b)) {
        (Some(n1), Some(n2)) if n2 >= n1 => (n1, n2)
        _ => return None
      }
    None =>
      match parse_line_num(s) {
        Some(n1) =>
          match end.bind(e => parse_line_num(e.clamped_view())) {
            Some(n2) if n2 >= n1 => (n1, n2)
            _ => (n1, n1)
          }
        None => return None
      }
  }
  Some(Lines(start=l1, end=l2))
}

///|
fn parse_sheet(start : String, end : String?) -> Anchor? {
  let (sheet, ref_part) = match start.rev_split_once("!") {
    Some((raw_sheet, r)) => {
      let t = raw_sheet.trim()
      let name = if t.length() >= 2 && t.has_prefix("'") && t.has_suffix("'") {
        t[1:t.length() - 1].to_owned().replace(old="''", new="'")
      } else {
        t.to_owned()
      }
      (if name.is_empty() { None } else { Some(name) }, r.trim().to_owned())
    }
    None => (None, start.trim().to_owned())
  }
  let (a, b) = match ref_part.split_once(":") {
    Some((l, r)) => (l.trim().to_owned(), r.trim().to_owned())
    None =>
      match end {
        Some(e) =>
          (
            ref_part,
            e.rev_split_once("!").map(p => p.1).unwrap_or(e).trim().to_owned(),
          )
        None => (ref_part, ref_part)
      }
  }
  let (c1, r1) = @mbtexcel.cell_name_to_coordinates(a.to_upper()) catch {
    _ => return None
  }
  let (c2, r2) = @mbtexcel.cell_name_to_coordinates(b.to_upper()) catch {
    _ => return None
  }
  guard r1 <= r2 && c1 <= c2 else { return None }
  let u1 = a.to_upper()
  let u2 = b.to_upper()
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
fn parse_anchor(excerpt : @workspace_file_ref.FileExcerptRef) -> Anchor? {
  guard excerpt.start is Some(raw) else { return None }
  let ext = excerpt.file.extension.unwrap_or("").to_lower()
  if ext == "docx" {
    let clean = (s : String) => {
      s.trim().strip_prefix("/docx/body/").unwrap_or(s.trim()).to_owned()
    }
    let s = clean(raw)
    if s.strip_prefix("heading:") is Some(h) && !h.trim().is_empty() {
      return Some(HeadingAnchor(h.trim().to_owned()))
    }
    if parse_idx(s, "p") is Some(p1) {
      let p2 = match excerpt.end.bind(e => parse_idx(clean(e), "p")) {
        Some(n) if n >= p1 => n
        _ => p1
      }
      return Some(DocxParagraph(start=p1, end=p2))
    }
    if parse_idx(s, "b") is Some(b1) {
      let b2 = match excerpt.end.bind(e => parse_idx(clean(e), "b")) {
        Some(n) if n >= b1 => n
        _ => b1
      }
      return Some(BlockRange(start=b1, end=b2))
    }
    let segs = s.split("/").map(v => v.trim().to_owned()).collect()
    guard !segs.is_empty() && parse_idx(segs[0], "t") is Some(table) else {
      return None
    }
    return Some(
      DocxTable(
        table~,
        row=if segs.length() >= 2 { parse_idx(segs[1], "r") } else { None },
        col=if segs.length() >= 3 { parse_idx(segs[2], "c") } else { None },
      ),
    )
  }
  if ext == "xlsx" {
    return parse_sheet(raw, excerpt.end)
  }
  if ext is ("csv" | "tsv") {
    return alt(parse_lines(raw, excerpt.end), () => {
      parse_sheet(raw, excerpt.end)
    })
  }
  if ext == "pptx" {
    let (sp, sh) = match raw.split_once("/") {
      Some((a, b)) => (a.trim(), Some(b.trim()))
      None => (raw.trim(), None)
    }
    let slide = alt(
      alt(parse_idx(sp, "slide"), () => {
        sp.strip_prefix("slide:").bind(parse_pos_int)
      }),
      () => sp.strip_prefix("slide=").bind(parse_pos_int),
    )
    guard slide is Some(n) else { return None }
    let sub = (t : StringView) => {
      let tail = t.split_once("/").map(p => p.1).unwrap_or(t).trim()
      alt(parse_idx(tail, "shape"), () => parse_idx(tail, "s"))
    }
    return Some(
      Slide(
        slide=n,
        shape_start=sh.bind(sub),
        shape_end=excerpt.end.bind(e => sub(e.clamped_view())),
      ),
    )
  }
  if ext == "pdf" {
    let (pp, bp) = match raw.split_once("/") {
      Some((a, b)) => (a.trim(), Some(b.trim()))
      None => (raw.trim(), None)
    }
    let page = alt(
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
    guard page is Some(n) else { return None }
    let sub = (t : StringView) => {
      let tail = t.split_once("/").map(p => p.1).unwrap_or(t).trim()
      alt(alt(parse_idx(tail, "b"), () => parse_idx(tail, "block")), () => {
        parse_idx(tail, "p")
      })
    }
    return Some(
      PdfPage(
        page=n,
        block_start=bp.bind(sub),
        block_end=excerpt.end.bind(e => sub(e.clamped_view())),
      ),
    )
  }
  if ext is ("md" | "markdown" | "mdx") {
    let t = raw.trim()
    if t.strip_prefix("heading:") is Some(h) && !h.trim().is_empty() {
      return Some(HeadingAnchor(h.trim().to_owned()))
    }
    match alt(parse_idx(t, "p"), () => parse_idx(t, "b")) {
      Some(b1) => {
        let b2 = match
          excerpt.end.bind(e => alt(parse_idx(e, "p"), () => parse_idx(e, "b"))) {
          Some(n) if n >= b1 => n
          _ => b1
        }
        return Some(BlockRange(start=b1, end=b2))
      }
      None => return parse_lines(raw, excerpt.end)
    }
  }
  parse_lines(raw, excerpt.end)
}

///|
/// Deep-link destination understood by `open_file` / `office_location`.
pub fn open_target(excerpt : @workspace_file_ref.FileExcerptRef) -> String {
  let path = excerpt.file.path
  match parse_anchor(excerpt) {
    Some(DocxParagraph(start~, ..)) =>
      "\{path}#paragraph=\{@uri.encode_component("/docx/body/p[\{start}]")}"
    Some(DocxTable(table~, row~, col~)) => {
      let sel = match (row, col) {
        (Some(r), Some(c)) => "/docx/body/t[\{table}]/r[\{r}]/c[\{c}]"
        (Some(r), None) => "/docx/body/t[\{table}]/r[\{r}]"
        _ => "/docx/body/t[\{table}]"
      }
      "\{path}#paragraph=\{@uri.encode_component(sel)}"
    }
    Some(HeadingAnchor(title)) if excerpt.file.extension == Some("docx") =>
      "\{path}#heading=\{@uri.encode_component(title)}"
    Some(SheetRange(sheet=Some(sheet), range_ref~, ..)) if excerpt.file.extension ==
      Some("xlsx") =>
      "\{path}#sheet=\{@uri.encode_component(sheet)}&range=\{@uri.encode_component(range_ref)}"
    Some(Slide(slide~, ..)) => "\{path}#slide=\{slide}"
    Some(PdfPage(page~, ..)) => "\{path}#page=\{page}"
    Some(Lines(start~, end~)) =>
      if end > start {
        "\{path}#L\{start}-L\{end}"
      } else {
        "\{path}#L\{start}"
      }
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
