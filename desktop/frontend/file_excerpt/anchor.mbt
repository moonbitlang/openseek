// Deep-link builder (reusing `@uri.encode_component` and `@mbtexcel`) and
// locale-aware user-facing labels over the shared `@workspace_file_ref.ExcerptAnchor`
// parser. Internal AST indices (`p[k]`, `shape[k]`, `b[k]`, `t[k]`) are never
// exposed in user-facing headers.

///|
using @workspace_file_ref {type ExcerptAnchor}

///|
fn[T] alt(first : T?, fallback : () -> T?) -> T? {
  match first {
    Some(_) => first
    None => fallback()
  }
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
fn canonical_cell_ref(col : Int32, row : Int32) -> String? {
  let name = @mbtexcel.column_number_to_name(col) catch { _ => return None }
  Some("\{name}\{row}")
}

///|
fn parse_anchor(excerpt : @workspace_file_ref.FileExcerptRef) -> ExcerptAnchor? {
  excerpt.parse_anchor()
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
    SheetLocation(sheet=Some(s), range~) => "\{s} \{range}"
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
