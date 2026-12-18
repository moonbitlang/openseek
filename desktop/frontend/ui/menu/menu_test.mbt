///|
test "root, trigger_attrs, context_attrs, and shared multi-row menu construct valid Val[Html]" {
  let dropdown : @rabbita.Val[@html.Html] = @menu.root(id="toolbar-menu", children=m => {
    let trig = m
      .is_anchored_to("toolbar-menu-trigger")
      .view(open => {
        @html.button(
          id="toolbar-menu-trigger",
          type_="button",
          attrs=m.trigger_attrs(
            target=(),
            element_id="toolbar-menu-trigger",
            open~,
            align=End,
            attrs=@html.Attrs::build().aria_label("Actions"),
          ),
          on_click=m.toggle(
            target=(),
            element_id="toolbar-menu-trigger",
            align=End,
          ),
          @html.span("Actions"),
        )
      })
    let surface = @menu.content(menu=m, children=_target => {
      @rabbita.Val::constant(
        @html.fragment([
          @menu.label("Workspace"),
          @menu.item(
            menu=m,
            title="Export as JSON",
            on_select=@cmd.none,
            "Export",
          ),
          @menu.separator(),
        ]),
      )
    })
    trig.view2(surface, (t, s) => @html.fragment([t, s]))
  })
  ignore(dropdown)

  let context : @rabbita.Val[@html.Html] = @menu.root(id="canvas-menu", children=m => {
    let trig = m
      .is_open()
      .view(open => {
        @html.div(
          id="canvas-menu-trigger",
          attrs=m.context_attrs(
            target=(),
            element_id="canvas-menu-trigger",
            open~,
            tabindex=0,
          ),
          "Right-click here",
        )
      })
    let surface = @menu.content(menu=m, children=_target => {
      @rabbita.Val::constant(
        @menu.item(menu=m, destructive=true, on_select=@cmd.none, "Clear"),
      )
    })
    trig.view2(surface, (t, s) => @html.fragment([t, s]))
  })
  ignore(context)

  let shared : @rabbita.Val[@html.Html] = @menu.root(
    id="sidebar-shared-menu",
    on_open_sub=_close => @sub.none,
    children=(m : @menu.Menu[String]) => {
      let row_btn = m
        .is_anchored_to("row-btn-1")
        .view(open => {
          @html.button(
            id="row-btn-1",
            type_="button",
            attrs=m.trigger_attrs(
              target="s1",
              element_id="row-btn-1",
              open~,
              side=Bottom,
              align=End,
            ),
            on_click=m.toggle(
              target="s1",
              element_id="row-btn-1",
              side=Bottom,
              align=End,
            ),
            "⋯",
          )
        })
      let surface = @menu.content(
        menu=m,
        aria_label=m
          .target()
          .map(t => t.map_or("Actions", id => "Actions " + id)),
        children=target => {
          target.view(id => {
            @menu.item(menu=m, on_select=@cmd.none, "Rename " + id)
          })
        },
      )
      row_btn.view2(surface, (b, s) => @html.fragment([b, s]))
    },
  )
  ignore(shared)
}
