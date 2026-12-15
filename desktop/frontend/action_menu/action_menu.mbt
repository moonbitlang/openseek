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
priv enum Anchor {
  Button
  Pointer(Int32, Int32)
}

///|
priv struct Open {
  target : String
  anchor : Anchor
}

///|
priv enum BridgeMsg {
  Requested(Open)
  MenuClosed
}

///|
const OpenEvent : String = "openseek-action-menu-open"

///|
const SharedActionMenuId : String = "action-menu"

///|
fn trigger_id(target : String) -> String {
  target + ":actions-trigger"
}

///|
fn dispatch_open(open : Open) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => {
    let detail = @js.Object::new()
    detail["target"] = open.target
    match open.anchor {
      Button => detail["anchor"] = "button"
      Pointer(x, y) => {
        detail["anchor"] = "pointer"
        detail["x"] = x
        detail["y"] = y
      }
    }
    let event = @dom.CustomEvent::new(
      OpenEvent,
      detail=@js.Optional::from_option(Some(detail.to_value())),
    )
    @dom.document().as_event_target().dispatch_event(event.as_event())
  })
}

///|
/// Build an ellipsis trigger for a stable target. The menu component owns
/// toggle state, positioning, and focus.
pub fn button_attrs(
  target : String,
  align_right~ : Bool = true,
  open_upward~ : Bool = false,
) -> @html.Attrs {
  @html.Attrs::build()
  .id(trigger_id(target))
  .data_set("action-menu-owner", target)
  .data_set("action-menu-align", if align_right { "end" } else { "start" })
  .data_set("action-menu-side", if open_upward { "top" } else { "bottom" })
  .aria_haspopup("menu")
  .aria_controls(SharedActionMenuId + "-content")
  .on_click(event => {
    event.stop_propagation()
    dispatch_open({ target, anchor: Button, })
  })
}

///|
/// Build the context-menu entry point for a stable target.
pub fn context_attrs(target : String) -> @html.Attrs {
  @html.Attrs::build()
  .id(target + ":context-trigger")
  .data_set("action-menu-context", target)
  .aria_haspopup("menu")
  .aria_controls(SharedActionMenuId + "-content")
  .on_contextmenu(event => {
    event.prevent_default()
    dispatch_open({
      target,
      anchor: Pointer(
        event.get_client_x().to_int(),
        event.get_client_y().to_int(),
      ),
    })
  })
  .on_keydown(event => {
    let is_context_key = match (event.key(), event.shift_key()) {
      ("ContextMenu", _) | ("F10", true) => true
      _ => false
    }
    guard is_context_key else { return @cmd.none }
    guard event.current_target().to_option() is Some(target_element) &&
      target_element.to_element() is Some(element) else {
      return @cmd.none
    }
    event.prevent_default()
    event.stop_propagation()
    let rect = element.get_bounding_client_rect()
    dispatch_open({
      target,
      anchor: Pointer(rect.get_left().to_int(), rect.get_bottom().to_int()),
    })
  })
}

///|
fn parse_open(event : @dom.Event) -> Open? {
  guard event.to_custom_event() is Some(event) else { return None }
  let detail = event.get_detail()
  let target : @js.Value = detail.get_with_string("target")
  let anchor : @js.Value = detail.get_with_string("anchor")
  guard target.is_string() && anchor.is_string() else { return None }
  let anchor = match anchor.cast() {
    "button" => Button
    "pointer" => {
      let x : @js.Value = detail.get_with_string("x")
      let y : @js.Value = detail.get_with_string("y")
      guard x.is_number() && y.is_number() else { return None }
      Pointer(x.cast(), y.cast())
    }
    _ => return None
  }
  Some({ target: target.cast(), anchor, })
}

///|
fn set_trigger_open(target : String, open : Bool) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if @dom.document().get_element_by_id(trigger_id(target)).to_option()
        is Some(trigger) {
        trigger.set_attribute("aria-expanded", open.to_string())
      }
      if @dom.document()
        .get_element_by_id(target + ":context-trigger")
        .to_option()
        is Some(trigger) {
        trigger.set_attribute("aria-expanded", open.to_string())
      }
    },
    kind=@cmd.after_render,
  )
}

///|
priv suberror OpenSubscription {
  OpenSubscription(@cmd.Emit[Open])
}

///|
fn open_subscription(emit : @cmd.Emit[Open]) -> @sub.Sub {
  @sub.custom_sub("action-menu-open", Local, OpenSubscription(emit), (
    payload,
    scheduler,
  ) => {
    guard payload is OpenSubscription(emit) else { return None }
    let mut emit = emit
    let target = @dom.document().as_event_target()
    let listener : @dom.Listener = event => {
      if parse_open(event) is Some(open) {
        scheduler.add(emit(open))
      }
    }
    target.add_event_listener(OpenEvent, listener)
    Some({
      unload: _ => target.remove_event_listener(OpenEvent, listener),
      update_tagger: payload => {
        guard payload is OpenSubscription(next) else { return }
        emit = next
      },
    })
  })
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
fn button_placement(target : String) -> (@menu.Side, @menu.Align) {
  let trigger = @dom.document()
    .get_element_by_id(trigger_id(target))
    .to_option()
  let side : @menu.Side = if trigger.bind(el => {
      el.get_attribute("data-action-menu-side")
    }) ==
    Some("top") {
    Top
  } else {
    Bottom
  }
  let align : @menu.Align = if trigger.bind(el => {
      el.get_attribute("data-action-menu-align")
    }) ==
    Some("start") {
    Start
  } else {
    End
  }
  (side, align)
}

///|
/// A row's button and menu share one scope; context menus remain owned by
/// the sidebar overlay so right-click keeps its pointer anchor and focus.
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
    children=m => {
      let trigger = m
        .is_anchored_to(trig_id)
        .view(open => {
          @rui.button(
            variant=Ghost,
            size=IconXs,
            id=trig_id,
            class~,
            title=definition.label,
            slot="dropdown-menu-trigger",
            attrs=m.trigger_attrs(
              target=(),
              element_id=trig_id,
              open~,
              align=End,
              attrs=@html.Attrs::build().aria_label(definition.label),
            ),
            on_click=m.toggle(target=(), element_id=trig_id, align=End),
            icon,
          )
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
fn[Input : Eq, Target : Eq] reactive_menu_body(
  menu : @menu.Menu[Target],
  input : @rabbita.Val[Input],
  target : @rabbita.Val[Target],
  resolve : (Input, Target) -> Definition?,
) -> @rabbita.Val[@html.Html] {
  let available = input.map2(target, (inp, t) => {
    resolve(inp, t).map_or(false, def => def.has_actions())
  })
  available.switch_by(
    ok => {
      if !ok {
        let (closed, _) = @rabbita.create_state_with_init(
          init=_ => ((), menu.close(restore_focus=false)),
          update=(s, _ : Unit, _) => (s, @cmd.none),
        )
        return closed.view(_ => @html.nothing)
      }
      input.view2(target, (inp, t) => {
        match resolve(inp, t) {
          Some(def) if def.has_actions() => render_entries(menu, def.entries)
          _ => @html.nothing
        }
      })
    },
    by=ok => ok.to_string(),
  )
}

///|
pub fn[Input : Eq] component(
  input : @rabbita.Val[Input],
  resolve : (Input, String) -> Definition?,
  on_open_change? : @cmd.Emit[Bool],
) -> @rabbita.Val[@html.Html] {
  let notify = on_open_change.unwrap_or(_ => @cmd.none)
  let (active_target, bridge_emit) = @rabbita.create_state_with_input(
    input~,
    init=(_, _) => ((None : String?), @cmd.none),
    update=(current, _inp, msg, _) => {
      match msg {
        MenuClosed =>
          match current {
            Some(prev) =>
              (None, @cmd.batch([set_trigger_open(prev, false), notify(false)]))
            None => (None, notify(false))
          }
        Requested(open) => {
          let clear_prev = current.map_or(@cmd.none, prev => {
            set_trigger_open(prev, false)
          })
          (
            Some(open.target),
            @cmd.batch([clear_prev, set_trigger_open(open.target, true)]),
          )
        }
      }
    },
  )
  ignore(active_target)
  @menu.root(
    id=SharedActionMenuId,
    on_open_change=open => {
      if open {
        notify(true)
      } else {
        bridge_emit(MenuClosed)
      }
    },
    on_open_sub=close => {
      @dismiss.on_back("action-menu-back", level=TopLayer, _ => close)
    },
    children=(m : @menu.Menu[String]) => {
      let (listener_node, _) = @rabbita.create_state_with_input(
        input~,
        init=(_, _) => ((), @cmd.none),
        update=(s, inp, req : Open, _) => {
          guard resolve(inp, req.target) is Some(def) && def.has_actions() else {
            return (s, m.close(restore_focus=false))
          }
          let open_cmd = match req.anchor {
            Button => {
              let (side, align) = button_placement(req.target)
              m.toggle(
                target=req.target,
                element_id=trigger_id(req.target),
                side~,
                align~,
              )
            }
            Pointer(x, y) =>
              m.open(target=req.target, anchor=Point(x, y), side_offset=0)
          }
          (s, @cmd.batch([bridge_emit(Requested(req)), open_cmd]))
        },
        subscriptions=(_, _, emit) => open_subscription(emit),
      )
      let surface = @menu.content(
        menu=m,
        aria_label=input.map2(m.target(), (inp, current) => {
          current
          .bind(target => resolve(inp, target))
          .map_or("Menu", def => def.label)
        }),
        class="action-menu",
        attrs=@html.Attrs::build()
          .on_click(event => {
            event.stop_propagation()
            @cmd.none
          })
          .on_contextmenu(event => {
            event.prevent_default()
            event.stop_propagation()
            @cmd.none
          }),
        children=target => reactive_menu_body(m, input, target, resolve),
      )
      surface.view2(listener_node, (html, _) => html)
    },
  )
}
