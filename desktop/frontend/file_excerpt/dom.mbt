// XSS-safe DOM renderer for `ExcerptContent`.
// Builds every DOM node exclusively via `document.createElement` + `textContent`
// with allowlisted tag names, classes, and raster `data:` URLs — zero `innerHTML`.

///|
// language = javascript
extern "js" fn dom_clear(container : @dom.Element) -> Unit =
  #|el => { el.replaceChildren(); }

///|
// language = javascript
extern "js" fn dom_create_element(
  tag : String,
  class_name : String,
) -> @dom.Element =
  #|(tag, cls) => {
  #|  const el = document.createElement(tag);
  #|  if (cls) el.className = cls;
  #|  return el;
  #|}

///|
// language = javascript
extern "js" fn dom_append(parent : @dom.Element, child : @dom.Element) -> Unit =
  #|(parent, child) => { parent.appendChild(child); }

///|
// language = javascript
extern "js" fn dom_append_text(parent : @dom.Element, text : String) -> Unit =
  #|(parent, text) => { parent.appendChild(document.createTextNode(text)); }

///|
// language = javascript
extern "js" fn dom_set_text(element : @dom.Element, text : String) -> Unit =
  #|(el, text) => { el.textContent = text; }

///|
fn append_styled_run(parent : @dom.Element, run : InlineRun) -> Unit {
  if run.text.is_empty() {
    return
  }
  let mut node : @dom.Element? = None
  let wrap = (tag : String, cls : String, inner : @dom.Element?) => {
    let el = dom_create_element(tag, cls)
    match inner {
      Some(child) => dom_append(el, child)
      None => dom_set_text(el, run.text)
    }
    Some(el)
  }
  if run.code {
    node = wrap("code", "excerpt-inline-code", node)
  }
  if run.strike {
    node = wrap("del", "", node)
  }
  if run.underline {
    node = wrap("u", "", node)
  }
  if run.italic {
    node = wrap("em", "", node)
  }
  if run.bold {
    node = wrap("strong", "", node)
  }
  if run.syntax_class is Some(cls) && !cls.is_empty() {
    node = wrap("span", cls, node)
  }
  match node {
    Some(el) => dom_append(parent, el)
    None => dom_append_text(parent, run.text)
  }
}

///|
fn append_inline_runs(parent : @dom.Element, runs : Array[InlineRun]) -> Unit {
  let mut active_mark : @dom.Element? = None
  for run in runs {
    if run.text.is_empty() {
      continue
    }
    if run.highlight {
      let mark = match active_mark {
        Some(existing) => existing
        None => {
          let created = dom_create_element("mark", "excerpt-focus")
          dom_append(parent, created)
          active_mark = Some(created)
          created
        }
      }
      append_styled_run(mark, run)
    } else {
      active_mark = None
      append_styled_run(parent, run)
    }
  }
}

///|
fn block_state_class(target : Bool, has_focus : Bool) -> String {
  if target && has_focus {
    " is-target has-focus"
  } else if target {
    " is-target"
  } else {
    " is-context"
  }
}

///|
fn render_doc_table(
  headers : Array[String],
  rows : Array[Array[String]],
  target : Bool,
  target_row : Int32?,
  target_col : Int32?,
  has_focus : Bool,
  focus : @workspace_file_ref.FocusSpec?,
) -> @dom.Element {
  let wrap = dom_create_element(
    "div",
    "excerpt-block excerpt-table-wrap\{block_state_class(target, has_focus)}",
  )
  let table = dom_create_element("table", "excerpt-table")
  if !headers.is_empty() {
    let thead = dom_create_element("thead", "")
    let tr = dom_create_element("tr", "")
    for c_idx, cell in headers {
      let is_cell_target = target &&
        (target_row is None || target_row == Some(1)) &&
        (target_col is None || target_col == Some(c_idx + 1))
      let th = dom_create_element(
        "th",
        if is_cell_target && (target_row is Some(_) || target_col is Some(_)) {
          "excerpt-cell is-target"
        } else {
          "excerpt-cell"
        },
      )
      let (runs, _, _) = apply_focus_to_text(
        cell,
        if is_cell_target {
          focus
        } else {
          None
        },
        max_chars=120,
      )
      append_inline_runs(th, runs)
      dom_append(tr, th)
    }
    dom_append(thead, tr)
    dom_append(table, thead)
  }
  if !rows.is_empty() {
    let tbody = dom_create_element("tbody", "")
    for r_idx, row in rows {
      let row_num = r_idx + 2
      let tr = dom_create_element("tr", "")
      for c_idx, cell in row {
        let is_cell_target = target &&
          (target_row is None || target_row == Some(row_num)) &&
          (target_col is None || target_col == Some(c_idx + 1))
        let td = dom_create_element(
          "td",
          if is_cell_target && (target_row is Some(_) || target_col is Some(_)) {
            "excerpt-cell is-target"
          } else {
            "excerpt-cell"
          },
        )
        let (runs, _, _) = apply_focus_to_text(
          cell,
          if is_cell_target {
            focus
          } else {
            None
          },
          max_chars=120,
        )
        append_inline_runs(td, runs)
        dom_append(tr, td)
      }
      dom_append(tbody, tr)
    }
    dom_append(table, tbody)
  }
  dom_append(wrap, table)
  wrap
}

///|
/// Render a structured `ExcerptContent` cleanly into `container`, replacing its
/// children using strictly allowlisted elements and `textContent`.
pub fn render_excerpt_to_dom(
  container : @dom.Element,
  content : ExcerptContent,
) -> Unit {
  dom_clear(container)
  match content {
    Document(blocks~, focus_matched~, ..) => {
      let doc = dom_create_element(
        "div",
        if focus_matched {
          "excerpt-doc has-focus-match"
        } else {
          "excerpt-doc"
        },
      )
      // When no inline focus phrase matched, group consecutive targeted blocks
      // under a single continuous margin rail instead of boxing each paragraph.
      let mut active_group : @dom.Element? = None
      let target_parent = (is_target : Bool) => {
        if !focus_matched && is_target {
          match active_group {
            Some(existing) => existing
            None => {
              let group = dom_create_element("div", "excerpt-target-group")
              dom_append(doc, group)
              active_group = Some(group)
              group
            }
          }
        } else {
          active_group = None
          doc
        }
      }
      for block in blocks {
        match block {
          Heading(level~, runs~, target~, has_focus~) => {
            let clamped = level.clamp(min=1, max=6)
            let tag = match clamped {
              1 => "h3"
              2 => "h4"
              3 => "h5"
              _ => "h6"
            }
            let el = dom_create_element(
              tag,
              "excerpt-block excerpt-heading excerpt-h\{clamped}\{block_state_class(target, has_focus)}",
            )
            append_inline_runs(el, runs)
            dom_append(target_parent(target), el)
          }
          Paragraph(runs~, bullet~, target~, has_focus~) => {
            let p = dom_create_element(
              "p",
              if bullet is Some(_) {
                "excerpt-block excerpt-para excerpt-list-item\{block_state_class(target, has_focus)}"
              } else {
                "excerpt-block excerpt-para\{block_state_class(target, has_focus)}"
              },
            )
            if bullet is Some(marker) {
              let b = dom_create_element("span", "excerpt-bullet")
              dom_set_text(b, "\{marker} ")
              dom_append(p, b)
            }
            append_inline_runs(p, runs)
            dom_append(target_parent(target), p)
          }
          Quote(runs~, target~, has_focus~) => {
            let q = dom_create_element(
              "blockquote",
              "excerpt-block excerpt-quote\{block_state_class(target, has_focus)}",
            )
            append_inline_runs(q, runs)
            dom_append(target_parent(target), q)
          }
          CodeSnippet(code~, target~, has_focus~, ..) => {
            let pre = dom_create_element(
              "pre",
              "excerpt-block excerpt-snippet-code\{block_state_class(target, has_focus)}",
            )
            let code_el = dom_create_element("code", "")
            dom_set_text(code_el, code)
            dom_append(pre, code_el)
            dom_append(target_parent(target), pre)
          }
          DocTable(
            headers~,
            rows~,
            target~,
            target_row~,
            target_col~,
            has_focus~,
            focus~,
          ) =>
            dom_append(
              target_parent(target),
              render_doc_table(
                headers, rows, target, target_row, target_col, has_focus, focus,
              ),
            )
          Ellipsis(_) => {
            active_group = None
            let ell = dom_create_element("div", "excerpt-ellipsis")
            dom_set_text(ell, "· · ·")
            dom_append(doc, ell)
          }
        }
      }
      dom_append(container, doc)
    }
    Code(lines~, ..) => {
      let pre = dom_create_element("div", "excerpt-code moonbit-source")
      for line in lines {
        let row = dom_create_element(
          "div",
          "excerpt-code-line\{block_state_class(line.target, line.has_focus)}",
        )
        let gutter = dom_create_element("span", "excerpt-line-no")
        gutter.set_attribute("aria-hidden", "true")
        dom_set_text(gutter, line.number.to_string())
        let code_span = dom_create_element("code", "excerpt-line-text")
        if line.runs.is_empty() {
          dom_append_text(code_span, " ")
        } else {
          append_inline_runs(code_span, line.runs)
        }
        dom_append(row, gutter)
        dom_append(row, code_span)
        dom_append(pre, row)
      }
      dom_append(container, pre)
    }
    Sheet(col_headers~, rows~, ..) => {
      let wrap = dom_create_element(
        "div", "excerpt-table-wrap excerpt-sheet-wrap",
      )
      let table = dom_create_element(
        "table", "excerpt-table excerpt-sheet-table",
      )
      let thead = dom_create_element("thead", "")
      let head_row = dom_create_element("tr", "")
      let corner = dom_create_element("th", "excerpt-sheet-gutter")
      corner.set_attribute("aria-hidden", "true")
      dom_append(head_row, corner)
      for col in col_headers {
        let th = dom_create_element("th", "excerpt-sheet-col")
        dom_set_text(th, col)
        dom_append(head_row, th)
      }
      dom_append(thead, head_row)
      dom_append(table, thead)
      let tbody = dom_create_element("tbody", "")
      for row in rows {
        if row.ellipsis_before {
          let sep_tr = dom_create_element("tr", "excerpt-sheet-ellipsis-row")
          let sep_td = dom_create_element("td", "excerpt-sheet-ellipsis")
          sep_td.set_attribute(
            "colspan",
            (col_headers.length() + 1).to_string(),
          )
          dom_set_text(sep_td, "⋯")
          dom_append(sep_tr, sep_td)
          dom_append(tbody, sep_tr)
        }
        let tr = dom_create_element(
          "tr",
          if row.is_header {
            "excerpt-sheet-header-row"
          } else {
            ""
          },
        )
        let row_th = dom_create_element("th", "excerpt-sheet-gutter")
        dom_set_text(row_th, row.row_number.to_string())
        dom_append(tr, row_th)
        for cell in row.cells {
          let cls = StringBuilder()
          cls.write_string("excerpt-cell")
          if cell.numeric {
            cls.write_string(" is-numeric")
          }
          if cell.target {
            cls.write_string(
              if cell.has_focus {
                " is-target has-focus"
              } else {
                " is-target"
              },
            )
          }
          let td = dom_create_element("td", cls.to_string())
          append_inline_runs(td, cell.runs)
          dom_append(tr, td)
        }
        dom_append(tbody, tr)
      }
      dom_append(table, tbody)
      dom_append(wrap, table)
      dom_append(container, wrap)
    }
    Image(data_url~, alt~) => {
      guard data_url.has_prefix("data:image/png;base64,") ||
        data_url.has_prefix("data:image/jpeg;base64,") ||
        data_url.has_prefix("data:image/webp;base64,") ||
        data_url.has_prefix("data:image/gif;base64,") else {
        return
      }
      let wrap = dom_create_element("div", "excerpt-image-wrap")
      let img = dom_create_element("img", "excerpt-image")
      img.set_attribute("src", data_url)
      img.set_attribute("alt", alt)
      img.set_attribute("loading", "lazy")
      img.set_attribute("decoding", "async")
      dom_append(wrap, img)
      dom_append(container, wrap)
    }
  }
}
