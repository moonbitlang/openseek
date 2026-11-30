///|
/// Active panel inside the left Office navigation rail for Word and PDF tabs.
#derive(Eq)
pub(all) enum OfficePagesTab {
  PagesThumbnails
  PagesOutline
}

///|
pub extend OfficePagesTab with Eq::{equal, not_equal}

///|
/// Resolved PDF bookmark entry emitted by `office-viewer`'s PDF.js runtime.
#derive(Eq)
pub(all) struct PdfOutlineItem {
  title : String
  page : Int32?
  items : Array[PdfOutlineItem]
}

///|
pub extend PdfOutlineItem with Eq::{equal, not_equal}

///|
fn parse_pdf_outline_depth(
  raw : Array[Json],
  depth : Int32,
) -> Array[PdfOutlineItem] {
  if depth > 8 {
    return []
  }
  let items : Array[PdfOutlineItem] = []
  for entry in raw {
    guard entry is Object(fields) else { continue }
    guard fields.get("title") is Some(String(raw_title)) else { continue }
    let title = raw_title.trim().to_owned()
    if title.is_empty() {
      continue
    }
    let page = match fields.get("page") {
      Some(value) => pdf_event_int(value)
      None => None
    }
    let children = match fields.get("items") {
      Some(Array(child_values)) =>
        parse_pdf_outline_depth(child_values, depth + 1)
      _ => []
    }
    items.push({ title, page, items: children, })
  }
  items
}

///|
fn parse_pdf_outline(raw : Array[Json]) -> Array[PdfOutlineItem] {
  parse_pdf_outline_depth(raw, 0)
}

///|
const WordOutlineScriptOpen = "<script type=\"application/json\" class=\"office-outline-metadata\">"

///|
/// Parse the inert Word heading outline script embedded by `office-viewer`.
fn parse_word_outline_from_surface(
  surface_html : String,
) -> Array[@office_viewer.WordOutlineEntry] {
  guard surface_html.rev_split_once(WordOutlineScriptOpen) is Some((_, rest)) else {
    return []
  }
  guard rest.split_once("</script>") is Some((payload, _)) else { return [] }
  let parsed = @json.parse(payload.to_owned()) catch { _ => return [] }
  let raw_items = match parsed {
    { "items": Array(items), .. } => items
    Array(items) => items
    _ => return []
  }
  let entries : Array[@office_viewer.WordOutlineEntry] = []
  for item in raw_items {
    guard item is Object(fields) else { continue }
    guard fields.get("title") is Some(String(raw_title)) else { continue }
    guard fields.get("level") is Some(level_json) &&
      pdf_event_int(level_json) is Some(level) else {
      continue
    }
    guard fields.get("selector") is Some(String(selector)) else { continue }
    guard fields.get("path") is Some(String(path)) else { continue }
    let title = raw_title.trim().to_owned()
    if title.is_empty() {
      continue
    }
    entries.push({ title, level: level.clamp(min=1, max=6), selector, path, })
  }
  entries
}

///|
fn word_outline_entries(
  state : State,
  path : @common.Uri,
  document : @office_viewer.RenderedDocument,
) -> Array[@office_viewer.WordOutlineEntry] {
  match state.office_outlines.get(path) {
    Some(entries) => entries
    None => parse_word_outline_from_surface(document.surface_html)
  }
}

///|
fn render_pdf_outline_items(
  dispatch : @cmd.Emit[Msg],
  items : Array[PdfOutlineItem],
  current_page : Int32,
  depth : Int32,
  out : Array[@html.Html],
) -> Unit {
  let clamped_depth = depth.clamp(min=0, max=5)
  for item in items {
    let active = item.page == Some(current_page)
    let page_badge = match item.page {
      Some(page) => @html.span(class="office-outline-page", page.to_string())
      None => @html.nothing
    }
    let attrs = @html.Attrs::build().style(
      "--outline-depth",
      clamped_depth.to_string(),
    )
    let attrs = if active { attrs.aria_current("location") } else { attrs }
    out.push(
      @html.button(
        type_="button",
        class=if active {
          "office-outline-item active"
        } else {
          "office-outline-item"
        },
        title=item.title,
        disabled=item.page is None,
        attrs~,
        on_click=match item.page {
          Some(page) => dispatch(PdfPageChanged(page.to_string()))
          None => @cmd.none
        },
        [@html.span(class="office-outline-title", item.title), page_badge],
      ),
    )
    if !item.items.is_empty() {
      render_pdf_outline_items(
        dispatch,
        item.items,
        current_page,
        depth + 1,
        out,
      )
    }
  }
}

///|
fn office_outline_view(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> @html.Html {
  guard ctx.active_history_diff is None && ctx.active_file is Some(path) else {
    return @html.nothing
  }
  let rows : Array[@html.Html] = []
  match state.docs.get(path) {
    Some({ state: TabPdf(document~, ..), .. }) if document.status == PdfReady =>
      render_pdf_outline_items(
        dispatch,
        document.outline,
        document.page,
        0,
        rows,
      )
    Some({ state: TabOffice(document~, ..), .. }) if document.kind == Word =>
      for entry in word_outline_entries(state, path, document) {
        let depth = (entry.level - 1).clamp(min=0, max=5)
        rows.push(
          @html.button(
            type_="button",
            class="office-outline-item",
            title=entry.title,
            attrs=@html.Attrs::build().style(
              "--outline-depth",
              depth.to_string(),
            ),
            on_click=dispatch(
              OfficeWordOutlineSelected(
                selector=entry.selector,
                path=entry.path,
                title=entry.title,
              ),
            ),
            [@html.span(class="office-outline-title", entry.title)],
          ),
        )
      }
    _ => return @html.nothing
  }
  if rows.is_empty() {
    @html.div(class="office-outline-empty", ui(locale, OfficeOutlineEmpty))
  } else {
    @html.div(
      class="office-outline-list",
      attrs=@html.Attrs::build().aria_label(ui(locale, OfficeOutlineList)),
      rows,
    )
  }
}

///|
extern "js" fn scroll_word_outline_target(
  surface_id : String,
  selector : String,
  path : String,
  title : String,
) -> Unit =
  #|(surfaceId, selector, path, title) => {
  #|  const host = typeof document === "object" ? document.getElementById(surfaceId) : null;
  #|  if (!host) return;
  #|  const normalize = value => String(value || "").replace(/\s+/g, " ").trim();
  #|  const texts = Array.from(host.querySelectorAll(".word-page svg text"));
  #|  let target = null;
  #|  if (selector) {
  #|    target = texts.find(node => node.getAttribute("data-source-selector") === selector) || null;
  #|  }
  #|  if (!target && path) {
  #|    target = texts.find(node =>
  #|      node.getAttribute("data-source-path") === path ||
  #|      node.getAttribute("data-comment-path") === path
  #|    ) || null;
  #|  }
  #|  if (!target && title) {
  #|    const wanted = normalize(title);
  #|    const groups = new Map();
  #|    for (const node of texts) {
  #|      const key =
  #|        node.getAttribute("data-source-selector") ||
  #|        node.getAttribute("data-comment-path") ||
  #|        node.getAttribute("data-source-path");
  #|      if (!key) continue;
  #|      let group = groups.get(key);
  #|      if (!group) {
  #|        group = [];
  #|        groups.set(key, group);
  #|      }
  #|      group.push(node);
  #|    }
  #|    for (const nodes of groups.values()) {
  #|      const joined = normalize(nodes.map(n => n.textContent || "").join(" "));
  #|      const compact = normalize(nodes.map(n => n.textContent || "").join(""));
  #|      if (joined === wanted || compact === wanted) {
  #|        target = nodes[0];
  #|        break;
  #|      }
  #|    }
  #|    if (!target) {
  #|      target = texts.find(node => normalize(node.textContent) === wanted) || null;
  #|    }
  #|  }
  #|  if (!target) return;
  #|  const hostRect = host.getBoundingClientRect();
  #|  const targetRect = target.getBoundingClientRect();
  #|  host.scrollTop = Math.max(0, host.scrollTop + targetRect.top - hostRect.top - 24);
  #|}
