///|
pub(all) struct RowContext {
  target : String
  revision : String
  content : @html.Html
  definition : Definition?
}

///|
pub impl Eq for RowContext with fn equal(a, b) {
  physical_equal(a, b)
}

///|
/// The visible content is the native context-menu trigger. Menu items resolve
/// reactively from the latest `RowContext` without tearing down the menu root
/// when unrelated row state updates.
pub fn row_context(
  input : @rabbita.Val[RowContext],
) -> @rabbita.Val[@html.Html] {
  input.switch_by(
    init => {
      let base_id = init.target + ":context"
      let trig_id = base_id + "-trigger"
      @menu.root(
        id=base_id,
        on_open_sub=close => {
          @dismiss.on_back("row-context-back", level=TopLayer, _ => close)
        },
        children=(m : @menu.Menu[Unit]) => {
          let trigger = input.view2(m.is_open(), (ctx, open) => {
            match ctx.definition {
              None => ctx.content
              Some(_) =>
                @html.div(
                  id=trig_id,
                  class="sidebar-context-trigger",
                  attrs=m.context_attrs(target=(), element_id=trig_id, open~),
                  ctx.content,
                )
            }
          })
          let surface = @menu.content(
            menu=m,
            aria_label=input.map(ctx => {
              ctx.definition.map_or("Menu", def => def.label)
            }),
            class="action-menu",
            attrs=surface_attrs(init.target),
            children=target => {
              reactive_menu_body(m, input, target, (ctx, _) => ctx.definition)
            },
          )
          trigger.view2(surface, (t, s) => @html.fragment([t, s]))
        },
      )
    },
    by=ctx => ctx.target,
  )
}
