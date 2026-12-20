// Pure declarative, XSS-safe Rabbita `@html.Html` renderer for `ExcerptContent`.
// Zero `innerHTML`, zero JS DOM FFI.

///|
fn render_styled_run(run : InlineRun) -> @html.Html {
  let mut node : @html.Html = @html.text(run.text)
  if run.code {
    node = @html.code(class="excerpt-inline-code", [node])
  }
  if run.strike {
    node = @html.del([node])
  }
  if run.underline {
    node = @html.u([node])
  }
  if run.italic {
    node = @html.em([node])
  }
  if run.bold {
    node = @html.strong([node])
  }
  if run.syntax_class is Some(cls) && !cls.is_empty() {
    node = @html.span(class=cls, [node])
  }
  node
}

///|
fn render_inline_runs(runs : Array[InlineRun]) -> Array[@html.Html] {
  let out : Array[@html.Html] = []
  let marked : Array[@html.Html] = []
  let flush_mark = () => {
    if !marked.is_empty() {
      out.push(@html.mark(class="excerpt-focus", marked.copy()))
      marked.clear()
    }
  }
  for run in runs {
    if run.text.is_empty() {
      continue
    }
    let node = render_styled_run(run)
    if run.highlight {
      marked.push(node)
    } else {
      flush_mark()
      out.push(node)
    }
  }
  flush_mark()
  out
}

///|
fn state_class(target : Bool, has_focus : Bool) -> String {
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
) -> @html.Html {
  let cell_node = (is_head : Bool, r_num : Int32, c_idx : Int32, text : String) => {
    let hit = target &&
      (target_row is None || target_row == Some(r_num)) &&
      (target_col is None || target_col == Some(c_idx + 1))
    let cls = if hit && (target_row is Some(_) || target_col is Some(_)) {
      "excerpt-cell is-target"
    } else {
      "excerpt-cell"
    }
    let (runs, _, _) = apply_focus_to_text(
      text,
      if hit {
        focus
      } else {
        None
      },
      max_chars=120,
    )
    if is_head {
      @html.th(class=cls, render_inline_runs(runs))
    } else {
      @html.td(class=cls, render_inline_runs(runs))
    }
  }
  let parts : Array[@html.Html] = []
  if !headers.is_empty() {
    parts.push(
      @html.thead([
        @html.tr(headers.mapi((c, text) => cell_node(true, 1, c, text))),
      ]),
    )
  }
  if !rows.is_empty() {
    parts.push(
      @html.tbody(
        rows.mapi((r, row) => {
          @html.tr(row.mapi((c, text) => cell_node(false, r + 2, c, text)))
        }),
      ),
    )
  }
  @html.div(
    class="excerpt-block excerpt-table-wrap\{state_class(target, has_focus)}",
    [@html.table(class="excerpt-table", parts)],
  )
}

///|
fn render_doc_block(block : ExcerptBlock) -> (@html.Html, Bool) {
  match block {
    Heading(level~, runs~, target~, has_focus~) => {
      let c = level.clamp(min=1, max=6)
      let cls = "excerpt-block excerpt-heading excerpt-h\{c}\{state_class(target, has_focus)}"
      let kids = render_inline_runs(runs)
      let el = match c {
        1 => @html.h3(class=cls, kids)
        2 => @html.h4(class=cls, kids)
        3 => @html.h5(class=cls, kids)
        _ => @html.h6(class=cls, kids)
      }
      (el, target)
    }
    Paragraph(runs~, bullet~, target~, has_focus~) => {
      let cls = (if bullet is Some(_) {
          "excerpt-block excerpt-para excerpt-list-item"
        } else {
          "excerpt-block excerpt-para"
        }) +
        state_class(target, has_focus)
      let kids : Array[@html.Html] = []
      if bullet is Some(marker) {
        kids.push(@html.span(class="excerpt-bullet", "\{marker} "))
      }
      kids.append(render_inline_runs(runs))
      (@html.p(class=cls, kids), target)
    }
    Quote(runs~, target~, has_focus~) =>
      (
        @html.blockquote(
          class="excerpt-block excerpt-quote\{state_class(target, has_focus)}",
          render_inline_runs(runs),
        ),
        target,
      )
    CodeSnippet(code~, target~, has_focus~, ..) =>
      (
        @html.pre(
          class="excerpt-block excerpt-snippet-code\{state_class(target, has_focus)}",
          [@html.code(code)],
        ),
        target,
      )
    DocTable(
      headers~,
      rows~,
      target~,
      target_row~,
      target_col~,
      has_focus~,
      focus~,
    ) =>
      (
        render_doc_table(
          headers, rows, target, target_row, target_col, has_focus, focus,
        ),
        target,
      )
    Ellipsis(_) => (@html.div(class="excerpt-ellipsis", "· · ·"), false)
  }
}

///|
/// Resolved location label carried by an extracted `ExcerptContent`, if any.
pub fn ExcerptContent::resolved_location(self : ExcerptContent) -> String? {
  match self {
    Document(resolved_location~, ..)
    | Code(resolved_location~, ..)
    | Sheet(resolved_location~, ..) => resolved_location
    Image(..) => None
  }
}

///|
/// Render structured `ExcerptContent` into declarative, XSS-safe Rabbita HTML.
pub fn render_excerpt_html(content : ExcerptContent) -> @html.Html {
  match content {
    Document(blocks~, focus_matched~, ..) => {
      let children : Array[@html.Html] = []
      let group : Array[@html.Html] = []
      let flush_group = () => {
        if !group.is_empty() {
          children.push(@html.div(class="excerpt-target-group", group.copy()))
          group.clear()
        }
      }
      for block in blocks {
        let (node, is_target) = render_doc_block(block)
        if !focus_matched && is_target {
          group.push(node)
        } else {
          flush_group()
          children.push(node)
        }
      }
      flush_group()
      @html.div(
        class=if focus_matched {
          "excerpt-doc has-focus-match"
        } else {
          "excerpt-doc"
        },
        children,
      )
    }
    Code(lines~, ..) =>
      @html.div(
        class="excerpt-code moonbit-source",
        lines.map(line => {
          @html.div(
            class="excerpt-code-line\{state_class(line.target, line.has_focus)}",
            [
              @html.span(
                class="excerpt-line-no",
                attrs=@html.Attrs::build().aria_hidden("true"),
                line.number.to_string(),
              ),
              @html.code(
                class="excerpt-line-text",
                if line.runs.is_empty() {
                  [@html.text(" ")]
                } else {
                  render_inline_runs(line.runs)
                },
              ),
            ],
          )
        }),
      )
    Sheet(col_headers~, rows~, ..) => {
      let head_cells : Array[@html.Html] = [
        @html.th(
          class="excerpt-sheet-gutter",
          attrs=@html.Attrs::build().aria_hidden("true"),
          "",
        ),
      ]
      for col in col_headers {
        head_cells.push(@html.th(class="excerpt-sheet-col", col))
      }
      let body_rows : Array[@html.Html] = []
      for row in rows {
        if row.ellipsis_before {
          body_rows.push(
            @html.tr(class="excerpt-sheet-ellipsis-row", [
              @html.td(
                class="excerpt-sheet-ellipsis",
                attrs=@html.Attrs::build().attribute(
                  "colspan",
                  (col_headers.length() + 1).to_string(),
                ),
                "⋯",
              ),
            ]),
          )
        }
        let cells : Array[@html.Html] = [
          @html.th(class="excerpt-sheet-gutter", row.row_number.to_string()),
        ]
        for cell in row.cells {
          let cls = "excerpt-cell" +
            (if cell.numeric { " is-numeric" } else { "" }) +
            (if cell.target { state_class(true, cell.has_focus) } else { "" })
          cells.push(@html.td(class=cls, render_inline_runs(cell.runs)))
        }
        body_rows.push(
          @html.tr(
            class=if row.is_header { "excerpt-sheet-header-row" } else { "" },
            cells,
          ),
        )
      }
      @html.div(class="excerpt-table-wrap excerpt-sheet-wrap", [
        @html.table(class="excerpt-table excerpt-sheet-table", [
          @html.thead([@html.tr(head_cells)]),
          @html.tbody(body_rows),
        ]),
      ])
    }
    Image(data_url~, alt~) =>
      if data_url.has_prefix("data:image/png;base64,") ||
        data_url.has_prefix("data:image/jpeg;base64,") ||
        data_url.has_prefix("data:image/webp;base64,") ||
        data_url.has_prefix("data:image/gif;base64,") {
        @html.div(class="excerpt-image-wrap", [
          @html.img(
            class="excerpt-image",
            src=data_url,
            alt~,
            attrs=@html.Attrs::build()
              .attribute("loading", "lazy")
              .attribute("decoding", "async"),
          ),
        ])
      } else {
        @html.nothing
      }
  }
}
