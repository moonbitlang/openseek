///|
#derive(Eq)
priv struct RowContextAnchor {
  x : Int32
  y : Int32
  seq : Int32
}

///|
#derive(Eq)
priv struct RowContextState {
  anchor : RowContextAnchor?
  next_seq : Int32
}

///|
priv enum RowContextMsg {
  RowContextOpen(Int32, Int32)
  RowContextClose(Int32)
}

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
/// The visible content is the context-menu trigger. Menu DOM, RUI dropdown
/// bindings, and top-layer dismiss subscriptions mount only while open; a
/// changed content revision replaces the row trigger instance.
pub fn row_context(
  input : @rabbita.Val[RowContext],
) -> @rabbita.Val[@html.Html] {
  input.switch_by(
    input => {
      guard input.definition is Some(definition) else {
        return @rabbita.Val::constant(input.content)
      }
      let trigger_id = input.target + ":context-trigger"
      let pointer_id = input.target + ":pointer-menu"
      let content_id = pointer_id + "-content"
      let (state, emit) = @rabbita.create_state(
        ({ anchor: None, next_seq: 0, } : RowContextState),
        update=(state, msg : RowContextMsg, _) => {
          match msg {
            RowContextOpen(x, y) => {
              let seq = state.next_seq + 1
              ({ anchor: Some({ x, y, seq, }), next_seq: seq, }, @cmd.none)
            }
            RowContextClose(seq) =>
              match state.anchor {
                Some(current) if current.seq == seq =>
                  ({ ..state, anchor: None, }, @cmd.none)
                _ => (state, @cmd.none)
              }
          }
        },
      )
      let anchor = state.map(state => state.anchor)
      let menu = @flow.switch(
        value=anchor,
        by=opt => {
          match opt {
            None => "0"
            Some(pos) => "1:\{pos.seq}"
          }
        },
        children=(init, _) => {
          guard init is Some(pos) else { return @flow.nothing }
          let close = emit(RowContextClose(pos.seq))
          @flow.with_sub(
            @rabbita.Val::constant(
              @flow.sub(
                @dismiss.on_back(
                  input.target + ":context-back",
                  level=TopLayer,
                  _ => @rui.popover_close(content_id),
                ),
              ),
            ),
            @rui.context_menu(
              id=pointer_id,
              default_open=true,
              on_open_change=visible => if visible { @cmd.none } else { close },
              scope => {
                @html.fragment([
                  @html.div(
                    style=[
                      "position:fixed;left:\{pos.x}px;top:\{pos.y}px;width:0;height:0;pointer-events:none",
                    ],
                    [
                      @rui.popover_anchor(
                        id=pointer_id + "-trigger-point",
                        style=[
                          "position:absolute;left:0;top:0;width:0;height:0;pointer-events:none",
                        ],
                        @html.nothing,
                      ),
                    ],
                  ),
                  @rui.context_menu_content(
                    scope,
                    aria_label=definition.label,
                    class="action-menu",
                    attrs=menu_surface_attrs(
                      input.target,
                      Some(trigger_id),
                      close,
                    ),
                    definition.entries.map(entry => {
                      match entry {
                        Separator => @rui.context_menu_separator()
                        Action(item) =>
                          @rui.context_menu_item(
                            scope,
                            disabled=!item.enabled,
                            destructive=item.destructive,
                            on_select=item.command,
                            class="action-menu-item",
                            title=item.title,
                            item_children(item),
                          )
                      }
                    }),
                  ),
                ])
              },
            ),
          )
        },
      )
      anchor.map2(menu, (anchor, menu) => {
        let open = anchor is Some(_)
        let trigger = @html.div(
          class="sidebar-context-trigger",
          attrs=@html.Attrs::build()
            .id(trigger_id)
            .tabindex(-1)
            .aria_haspopup("menu")
            .aria_expanded(if open { "true" } else { "false" })
            .aria_controls(content_id)
            .on_contextmenu(event => {
              if event.get_default_prevented() {
                return @cmd.none
              }
              event.prevent_default()
              emit(
                RowContextOpen(
                  event.get_client_x().round().to_int(),
                  event.get_client_y().round().to_int(),
                ),
              )
            })
            .on_keydown(event => {
              if event.get_default_prevented() {
                return @cmd.none
              }
              let key = event.key()
              guard key == "ContextMenu" || (event.shift_key() && key == "F10") else {
                return @cmd.none
              }
              guard event.current_target().to_option() is Some(target_element) &&
                target_element.to_element() is Some(element) else {
                return @cmd.none
              }
              event.prevent_default()
              event.stop_propagation()
              let rect = element.get_bounding_client_rect()
              emit(
                RowContextOpen(
                  (rect.get_left() + 8.0).round().to_int(),
                  (rect.get_top() + 8.0).round().to_int(),
                ),
              )
            }),
          input.content,
        )
        @html.fragment([trigger, menu])
      })
    },
    by=input => input.revision,
  )
}
