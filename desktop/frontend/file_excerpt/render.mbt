// Pure declarative, XSS-safe Rabbita `@html.Html` renderer for `ExcerptContent`.

///|
fn render_run(run : InlineRun) -> @html.Html {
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
fn render_runs(runs : Array[InlineRun]) -> Array[@html.Html] {
  let out : Array[@html.Html] = []
  let marked : Array[@html.Html] = []
  let flush = () => {
    if !marked.is_empty() {
      out.push(@html.mark(class="excerpt-focus", marked.copy()))
      marked.clear()
    }
  }
  for run in runs {
    if run.text.is_empty() {
      continue
    }
    let node = render_run(run)
    if run.highlight {
      marked.push(node)
    } else {
      flush()
      out.push(node)
    }
  }
  flush()
  out
}

///|
fn state_cls(target : Bool, has_focus : Bool) -> String {
  if target && has_focus {
    " is-target has-focus"
  } else if target {
    " is-target"
  } else {
    " is-context"
  }
}

///|
fn render_block(block : ExcerptBlock) -> @html.Html {
  let sc = state_cls(block.target, block.has_focus)
  match block.kind {
    Heading(level~, runs~) => {
      let c = level.clamp(min=1, max=6)
      let cls = "excerpt-block excerpt-heading excerpt-h\{c}\{sc}"
      let kids = render_runs(runs)
      match c {
        1 => @html.h3(class=cls, kids)
        2 => @html.h4(class=cls, kids)
        3 => @html.h5(class=cls, kids)
        _ => @html.h6(class=cls, kids)
      }
    }
    Paragraph(runs~, bullet~) => {
      let cls = (if bullet is Some(_) {
          "excerpt-block excerpt-para excerpt-list-item"
        } else {
          "excerpt-block excerpt-para"
        }) +
        sc
      let kids : Array[@html.Html] = []
      if bullet is Some(marker) {
        kids.push(@html.span(class="excerpt-bullet", "\{marker} "))
      }
      kids.append(render_runs(runs))
      @html.p(class=cls, kids)
    }
    Quote(runs~) =>
      @html.blockquote(
        class="excerpt-block excerpt-quote\{sc}",
        render_runs(runs),
      )
    CodeSnippet(runs~) =>
      @html.pre(class="excerpt-block excerpt-snippet-code\{sc}", [
        @html.code(render_runs(runs)),
      ])
    DocTable(headers~, rows~, target_row~, target_col~, focus~) => {
      let cell = (head : Bool, rn : Int32, ci : Int32, text : String) => {
        let hit = block.target &&
          (target_row is None || target_row == Some(rn)) &&
          (target_col is None || target_col == Some(ci + 1))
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
        if head {
          @html.th(class=cls, render_runs(runs))
        } else {
          @html.td(class=cls, render_runs(runs))
        }
      }
      let parts : Array[@html.Html] = []
      if !headers.is_empty() {
        parts.push(
          @html.thead([@html.tr(headers.mapi((c, t) => cell(true, 1, c, t)))]),
        )
      }
      if !rows.is_empty() {
        parts.push(
          @html.tbody(
            rows.map(pair => {
              let (rn, row) = pair
              @html.tr(row.mapi((c, t) => cell(false, rn, c, t)))
            }),
          ),
        )
      }
      @html.div(class="excerpt-block excerpt-table-wrap\{sc}", [
        @html.table(class="excerpt-table", parts),
      ])
    }
    Ellipsis => @html.div(class="excerpt-ellipsis", "· · ·")
  }
}

///|
fn code_line_no_width(lines : Array[CodeLine]) -> String? {
  let mut max_line : Int32 = 0
  for line in lines {
    if line.number > max_line {
      max_line = line.number
    }
  }
  if max_line >= 10000 {
    Some("\{max_line.to_string().length()}.2ch")
  } else {
    None
  }
}

///|
/// Structured location carried by an extracted `ExcerptContent`, if any.
pub fn ExcerptContent::location(self : ExcerptContent) -> ExcerptLocation? {
  match self.inner {
    Document(location~, ..) | Code(location~, ..) | Sheet(location~, ..) =>
      location
    Image(..) => None
  }
}

///|
/// Render structured `ExcerptContent` into declarative, XSS-safe Rabbita HTML.
pub fn render_excerpt_html(content : ExcerptContent) -> @html.Html {
  match content.inner {
    Document(blocks~, focus_matched~, ..) => {
      let children : Array[@html.Html] = []
      let group : Array[@html.Html] = []
      let flush = () => {
        if !group.is_empty() {
          children.push(@html.div(class="excerpt-target-group", group.copy()))
          group.clear()
        }
      }
      for block in blocks {
        let node = render_block(block)
        if !focus_matched && block.target {
          group.push(node)
        } else {
          flush()
          children.push(node)
        }
      }
      flush()
      @html.div(
        class=if focus_matched {
          "excerpt-doc has-focus-match"
        } else {
          "excerpt-doc"
        },
        children,
      )
    }
    Code(lines~, truncated~, ..) => {
      let rows = lines.map(line => {
        @html.div(
          class="excerpt-code-line\{state_cls(line.target, line.has_focus)}",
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
                render_runs(line.runs)
              },
            ),
          ],
        )
      })
      if truncated {
        rows.push(@html.div(class="excerpt-ellipsis", "· · ·"))
      }
      let attrs = code_line_no_width(lines).map(width => {
        @html.Attrs::build().style("--excerpt-line-no-width", width)
      })
      @html.div(class="excerpt-code moonbit-source", attrs?, rows)
    }
    Sheet(col_headers~, rows~, truncated~, ..) => {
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
            (if cell.target { state_cls(true, cell.has_focus) } else { "" })
          cells.push(@html.td(class=cls, render_runs(cell.runs)))
        }
        body_rows.push(
          @html.tr(
            class=if row.is_header { "excerpt-sheet-header-row" } else { "" },
            cells,
          ),
        )
      }
      if truncated {
        body_rows.push(
          @html.tr(class="excerpt-sheet-ellipsis-row", [
            @html.td(
              class="excerpt-sheet-ellipsis",
              attrs=@html.Attrs::build().attribute(
                "colspan",
                (col_headers.length() + 1).to_string(),
              ),
              "· · ·",
            ),
          ]),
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
