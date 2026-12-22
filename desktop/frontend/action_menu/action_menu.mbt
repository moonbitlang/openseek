///|
pub(all) struct Item {
  label : String
  title : String
  icon : @html.Html?
  enabled : Bool
  destructive : Bool
  command : @cmd.Cmd
}

///|
pub(all) enum Entry {
  Action(Item)
  Separator
}

///|
/// Current menu meaning for one target. The open state retains only the
/// target and gesture; callers resolve this definition from their latest
/// input whenever it is rendered or acted upon.
pub(all) struct Definition {
  label : String
  entries : Array[Entry]
}

///|
/// Definitions contain commands. A newly resolved definition must always
/// replace the previous commands, even when its labels are unchanged.
pub impl Eq for Definition with fn equal(a, b) {
  physical_equal(a, b)
}

///|
fn Definition::has_actions(self : Definition) -> Bool {
  self.entries.any(entry => entry is Action(_))
}

///|
fn surface_attrs(target : String) -> @html.Attrs {
  @html.Attrs::build()
  .data_set("action-menu-surface", target)
  .on_click(event => {
    event.stop_propagation()
    @cmd.none
  })
  .on_contextmenu(event => {
    event.prevent_default()
    event.stop_propagation()
    @cmd.none
  })
}

///|
fn item_children(item : Item) -> Array[@html.Html] {
  [
    item.icon.unwrap_or(@html.span(class="action-menu-icon-placeholder", "")),
    @html.span(item.label),
  ]
}

///|
fn[T] render_entries(
  menu : @menu.Menu[T],
  entries : Array[Entry],
) -> @html.Html {
  @html.fragment(
    entries.map(entry => {
      match entry {
        Separator => @menu.separator()
        Action(it) =>
          @menu.item(
            menu~,
            disabled=!it.enabled,
            destructive=it.destructive,
            attrs?=if it.destructive {
              Some(
                @html.Attrs::build().data_set("testid", "destructive-action"),
              )
            } else {
              None
            },
            class="action-menu-item",
            title=it.title,
            on_select=it.command,
            item_children(it),
          )
      }
    }),
  )
}

///|
/// A standalone dropdown with a fixed set of actions.
pub fn dropdown(
  target : String,
  definition : Definition,
  class~ : String,
  icon : @html.Html,
) -> @rabbita.Val[@html.Html] {
  let trig_id = target + ":actions-trigger"
  @menu.root(
    id=target + ":actions",
    on_open_sub=close => {
      @dismiss.on_back("dropdown-menu-back", level=TopLayer, _ => close)
    },
    children=(m : @menu.Menu[String]) => {
      let trigger = m
        .is_anchored_to(trig_id)
        .view(open => {
          row_button(m, target, definition.label, open~, class~, icon)
        })
      let surface = @menu.content(
        menu=m,
        aria_label=@rabbita.Val::constant(definition.label),
        class="action-menu",
        attrs=surface_attrs(target),
        children=_ => {
          @rabbita.Val::constant(render_entries(m, definition.entries))
        },
      )
      trigger.view2(surface, (t, s) => @html.fragment([t, s]))
    },
  )
}

///|
/// The caller derives the current definition from the menu target and its
/// own data. Retire the surface when that target is no longer actionable.
pub fn[T : Eq] content(
  menu : @menu.Menu[T],
  definition : @rabbita.Val[Definition?],
) -> @rabbita.Val[@html.Html] {
  @menu.content(
    menu~,
    aria_label=definition.map(def => def.map_or("Menu", d => d.label)),
    class="action-menu",
    attrs=surface_attrs(menu.id()),
    children=_ => {
      definition.switch_by(
        initial => {
          guard initial is Some(def) && def.has_actions() else {
            let (closed, _) = @rabbita.create_state_with_init(
              init=_ => ((), menu.close(restore_focus=false)),
              update=(s, _ : Unit, _) => (s, @cmd.none),
            )
            return closed.view(_ => @html.nothing)
          }
          definition.view(current => {
            match current {
              Some(def) => render_entries(menu, def.entries)
              None => @html.nothing
            }
          })
        },
        by=current => {
          if current is Some(def) && def.has_actions() {
            "visible"
          } else {
            "closed"
          }
        },
      )
    },
  )
}
