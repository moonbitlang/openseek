///|
/// Opaque controller handle for a headless `Menu[T]` instance.
///
/// One `Menu[T]` can be shared across any number of triggers (`Element` button
/// triggers and `Point` context-menu triggers) while owning a single floating
/// surface, keyboard roving-focus loop, automatic focus restoration, and
/// outside-click / external-scroll dismissal.
struct Menu[T] {
  id : String
  content_id : String
  session : @rabbita.Val[Session[T]?]
  emit : @cmd.Emit[Msg[T]]
}

///|
/// Return the base id passed to `root`.
pub fn[T] Menu::id(self : Menu[T]) -> String {
  self.id
}

///|
/// Return the DOM id of the floating `content` element (for `aria-controls`).
pub fn[T] Menu::content_id(self : Menu[T]) -> String {
  self.content_id
}

///|
/// Reactive open flag for this menu.
pub fn[T : Eq] Menu::is_open(self : Menu[T]) -> @rabbita.Val[Bool] {
  self.session.map(s => s is Some(_))
}

///|
/// Reactive flag indicating whether this menu is currently anchored to
/// `Anchor::Element(element_id)` (useful for `aria-expanded` on individual
/// triggers when multiple rows share one menu).
pub fn[T : Eq] Menu::is_anchored_to(
  self : Menu[T],
  element_id : String,
) -> @rabbita.Val[Bool] {
  self.session.map(s => {
    match s {
      Some(cur) => cur.anchor == Element(element_id)
      None => false
    }
  })
}

///|
/// Reactive active target payload while open (`None` when closed).
pub fn[T : Eq] Menu::target(self : Menu[T]) -> @rabbita.Val[T?] {
  self.session.map(s => s.map(cur => cur.target))
}

///|
/// Open (or reposition) the menu at `anchor` for `target`.
///
/// Focus restoration is captured automatically from `document.activeElement`
/// (with `Element(id)` fallback when focus is on `body`).
pub fn[T] Menu::open(
  self : Menu[T],
  target~ : T,
  anchor~ : Anchor,
  side~ : Side = Bottom,
  align~ : Align = Start,
  side_offset~ : Int32 = 4,
  align_offset~ : Int32 = 0,
  margin~ : Int32 = 8,
  focus_last~ : Bool = false,
) -> @cmd.Cmd {
  (self.emit)(
    Open(
      target~,
      anchor~,
      placement=default_placement(
        side~,
        align~,
        side_offset~,
        align_offset~,
        margin~,
      ),
      focus_last~,
    ),
  )
}

///|
/// Toggle the menu for `element_id`: closes if currently anchored to the same
/// element, otherwise opens (or switches) to `element_id`.
pub fn[T] Menu::toggle(
  self : Menu[T],
  target~ : T,
  element_id~ : String,
  side~ : Side = Bottom,
  align~ : Align = Start,
  side_offset~ : Int32 = 4,
  align_offset~ : Int32 = 0,
  margin~ : Int32 = 8,
) -> @cmd.Cmd {
  (self.emit)(
    ToggleElement(
      target~,
      element_id~,
      placement=default_placement(
        side~,
        align~,
        side_offset~,
        align_offset~,
        margin~,
      ),
    ),
  )
}

///|
/// Close the menu, optionally restoring focus to the automatically captured
/// trigger / previously focused element.
pub fn[T] Menu::close(
  self : Menu[T],
  restore_focus~ : Bool = false,
) -> @cmd.Cmd {
  (self.emit)(Close(restore_focus~))
}

///|
/// Headless menu root owning a single shared menu state and active-only
/// dismissal/reposition subscriptions.
///
/// - Set `close_on_resize` when a viewport change should dismiss the menu.
///   By default it stays open and follows its anchor.
/// - Pass `on_open_sub` to attach extra subscriptions while the menu is open
///   (for example `@dismiss.on_back` on top-layer dismissal). The callback
///   receives a `close` command that closes the menu and restores focus.
pub fn[T : Eq] root(
  id~ : String,
  on_open_change? : (Bool) -> @cmd.Cmd,
  on_open_sub? : (@cmd.Cmd) -> @sub.Sub,
  close_on_resize~ : Bool = false,
  children~ : (Menu[T]) -> @rabbita.Val[@html.Html],
) -> @rabbita.Val[@html.Html] {
  let content_id = id + "-content"
  let (model, emit) = @rabbita.create_state(
    initial_model(),
    update=(current, msg, _emit) => {
      update_model(content_id~, on_open_change~, current, msg)
    },
    subscriptions=(current, emit) => {
      match current.session {
        None => @sub.none
        Some(sess) => {
          let ignore_trigger_id = match sess.anchor {
            Element(el_id) => Some(el_id)
            Point(_, _) => None
          }
          let close_with_focus = emit(Close(restore_focus=true))
          let subs : Array[@sub.Sub] = [
            on_menu_outside_dismiss(
              key=content_id + "-outside",
              content_id~,
              ignore_trigger_id~,
              on_dismiss=@cmd.Emit(_ => emit(Close(restore_focus=false))),
            ),
            @sub.on_resize(
              @cmd.Emit(_ => {
                if close_on_resize {
                  emit(Close(restore_focus=false))
                } else {
                  emit(Reposition)
                }
              }),
            ),
            @sub.on_key_down(
              @cmd.Emit(kb => {
                if kb.key() == "Escape" {
                  close_with_focus
                } else {
                  @cmd.none
                }
              }),
            ),
          ]
          if on_open_sub is Some(extra) {
            subs.push(extra(close_with_focus))
          }
          @sub.batch(subs)
        }
      }
    },
  )
  let session = model.map(m => m.session)
  let handle : Menu[T] = { id, content_id, session, emit, }
  children(handle)
}

///|
/// Floating menu surface mounted only while `menu` is open.
///
/// - Renders with `popover="manual"` so it lives in the browser top layer
///   without being clipped by `overflow: hidden` ancestors.
/// - Handles `ArrowDown`, `ArrowUp`, `Home`, `End`, `Enter`, `Space`,
///   `Escape`, and `Tab` keyboard navigation.
/// - Passes a reactive `Val[T]` target into `children` so dynamic menu items
///   stay up to date without rebuilding the menu instance.
pub fn[T : Eq] content(
  menu~ : Menu[T],
  aria_label~ : @rabbita.Val[String] = @rabbita.Val::constant("Menu"),
  class? : String,
  style~ : Array[String] = [],
  attrs? : @html.Attrs,
  children~ : (@rabbita.Val[T]) -> @rabbita.Val[@html.Html],
) -> @rabbita.Val[@html.Html] {
  let content_id = menu.content_id
  menu.session.switch_by(
    init => {
      match init {
        None => @rabbita.Val::constant(@html.nothing)
        Some(init_sess) => {
          let target_val = menu.session.map(opt => {
            match opt {
              Some(s) => s.target
              None => init_sess.target
            }
          })
          children(target_val).view2(aria_label, (body, label_text) => {
            let base_attrs = match attrs {
              Some(a) => a.copy()
              None => @html.Attrs::build()
            }
            @html.div(
              id=content_id,
              class?,
              // A top-layer popover still inherits pointer-events from its
              // ancestors, including hit-transparent toolbar containers.
              style=["pointer-events:auto", ..style],
              attrs=base_attrs
                .role("menu")
                .tabindex(-1)
                .popover("manual")
                .aria_label(label_text)
                .data_set("slot", "menu-content")
                .data_set("state", "open")
                .on_keydown(event => {
                  match event.key() {
                    "ArrowDown" => {
                      event.prevent_default()
                      move_menu_focus_cmd(content_id~, target=Step(1))
                    }
                    "ArrowUp" => {
                      event.prevent_default()
                      move_menu_focus_cmd(content_id~, target=Step(-1))
                    }
                    "Home" => {
                      event.prevent_default()
                      move_menu_focus_cmd(content_id~, target=First)
                    }
                    "End" => {
                      event.prevent_default()
                      move_menu_focus_cmd(content_id~, target=Last)
                    }
                    "Enter" | " " => {
                      event.prevent_default()
                      activate_focused_item_cmd(content_id~)
                    }
                    "Escape" => {
                      event.prevent_default()
                      event.stop_propagation()
                      menu.close(restore_focus=true)
                    }
                    "Tab" => menu.close(restore_focus=false)
                    _ => @cmd.none
                  }
                }),
              body,
            )
          })
        }
      }
    },
    by=opt => if opt is Some(_) { "1" } else { "0" },
  )
}

///|
/// Interactive item inside a `content` surface.
pub fn[T, C : @html.IsChildren] item(
  menu~ : Menu[T],
  disabled~ : Bool = false,
  destructive~ : Bool = false,
  close_on_select~ : Bool = true,
  title? : String,
  class? : String,
  style~ : Array[String] = [],
  attrs? : @html.Attrs,
  on_select~ : @cmd.Cmd,
  children : C,
) -> @html.Html {
  let content_id = menu.content_id
  let base_attrs = match attrs {
    Some(a) => a.copy()
    None => @html.Attrs::build()
  }
  let base_attrs = base_attrs
    .role("menuitem")
    .tabindex(-1)
    .aria_disabled(if disabled { "true" } else { "false" })
    .data_set("slot", "menu-item")
    .on_mouseenter(event => {
      if disabled {
        @cmd.none
      } else {
        match event.current_target().to_option() {
          Some(el) => focus_item_element_cmd(content_id~, el)
          None => @cmd.none
        }
      }
    })
  let item_attrs = if destructive {
    base_attrs.data_set("variant", "destructive")
  } else {
    base_attrs
  }
  let click_cmd = if disabled {
    @cmd.none
  } else if close_on_select {
    @cmd.batch([on_select, menu.close(restore_focus=true)])
  } else {
    on_select
  }
  @html.button(
    type_="button",
    class?,
    title?,
    style~,
    disabled~,
    attrs=item_attrs,
    on_click=click_cmd,
    children,
  )
}

///|
/// Visual separator between groups of items in a menu.
pub fn separator(class? : String, style~ : Array[String] = []) -> @html.Html {
  @html.div(
    class?,
    style~,
    attrs=@html.Attrs::build()
      .role("separator")
      .data_set("slot", "menu-separator"),
    @html.nothing,
  )
}

///|
/// Non-interactive section heading inside a menu.
pub fn label(
  text : String,
  title? : String,
  class? : String,
  style~ : Array[String] = [],
) -> @html.Html {
  @html.div(
    class?,
    title?,
    style~,
    attrs=@html.Attrs::build().data_set("slot", "menu-label"),
    text,
  )
}

///|
/// Build ARIA and keyboard attributes for a button trigger bound to
/// `element_id`. Combine with `on_click=menu.toggle(target~, element_id~, ...)`
/// on any button element (such as `@rui.button` or `@html.button`).
///
/// Supports `ArrowDown` / `Enter` / `Space` (opening on the first item) and
/// `ArrowUp` (opening on the last item).
pub fn[T] Menu::trigger_attrs(
  self : Menu[T],
  target~ : T,
  element_id~ : String,
  open~ : Bool,
  disabled~ : Bool = false,
  side~ : Side = Bottom,
  align~ : Align = Start,
  side_offset~ : Int32 = 4,
  align_offset~ : Int32 = 0,
  margin~ : Int32 = 8,
  attrs? : @html.Attrs,
) -> @html.Attrs {
  let base_attrs = match attrs {
    Some(a) => a.copy()
    None => @html.Attrs::build()
  }
  base_attrs
  .aria_haspopup("menu")
  .aria_expanded(if open { "true" } else { "false" })
  .aria_controls(self.content_id)
  .data_set("slot", "dropdown-menu-trigger")
  .data_set("state", if open { "open" } else { "closed" })
  .on_keydown(event => {
    if disabled || open {
      @cmd.none
    } else {
      match event.key() {
        "ArrowDown" | "Enter" | " " => {
          event.prevent_default()
          self.open(
            target~,
            anchor=Element(element_id),
            side~,
            align~,
            side_offset~,
            align_offset~,
            margin~,
          )
        }
        "ArrowUp" => {
          event.prevent_default()
          self.open(
            target~,
            anchor=Element(element_id),
            side~,
            align~,
            side_offset~,
            align_offset~,
            margin~,
            focus_last=true,
          )
        }
        _ => @cmd.none
      }
    }
  })
}

///|
/// Build ARIA, right-click, and `Shift+F10` / `ContextMenu`-key attributes for
/// a context-menu region bound to `element_id`.
pub fn[T] Menu::context_attrs(
  self : Menu[T],
  target~ : T,
  element_id~ : String,
  open~ : Bool,
  tabindex~ : Int32 = -1,
  side~ : Side = Bottom,
  align~ : Align = Start,
  side_offset~ : Int32 = 0,
  align_offset~ : Int32 = 0,
  margin~ : Int32 = 8,
  attrs? : @html.Attrs,
) -> @html.Attrs {
  let base_attrs = match attrs {
    Some(a) => a.copy()
    None => @html.Attrs::build()
  }
  base_attrs
  .tabindex(tabindex)
  .aria_haspopup("menu")
  .aria_expanded(if open { "true" } else { "false" })
  .aria_controls(self.content_id)
  .data_set("slot", "context-menu-trigger")
  .data_set("state", if open { "open" } else { "closed" })
  .on_contextmenu(event => {
    event.prevent_default()
    self.open(
      target~,
      anchor=Point(
        event.get_client_x().round().to_int(),
        event.get_client_y().round().to_int(),
      ),
      side_offset=0,
      margin~,
    )
  })
  .on_keydown(event => {
    let is_context_shortcut = match (event.key(), event.shift_key()) {
      ("ContextMenu", _) | ("F10", true) => true
      _ => false
    }
    if is_context_shortcut {
      event.prevent_default()
      self.open(
        target~,
        anchor=Element(element_id),
        side~,
        align~,
        side_offset~,
        align_offset~,
        margin~,
      )
    } else {
      @cmd.none
    }
  })
}
