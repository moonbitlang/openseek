///|
/// Opaque controller handle for a headless `Modal[T]` instance.
///
/// Owns a single top-layer native `<dialog>` surface (opened via `show_modal`),
/// `Escape` and backdrop dismissal, automatic focus restoration, and active-only
/// subscriptions while open.
struct Modal[T] {
  id : String
  content_id : String
  title_id : String
  description_id : String
  session : @rabbita.Val[Session[T]?]
  emit : @cmd.Emit[Msg[T]]
  backdrop_armed : Ref[Bool]
}

///|
/// Return the base id passed to `root`.
pub fn[T] Modal::id(self : Modal[T]) -> String {
  self.id
}

///|
/// Return the DOM id of the `<dialog>` `content` element (for `aria-controls`).
pub fn[T] Modal::content_id(self : Modal[T]) -> String {
  self.content_id
}

///|
/// Return the DOM id applied by `title` (for `aria-labelledby`).
pub fn[T] Modal::title_id(self : Modal[T]) -> String {
  self.title_id
}

///|
/// Return the DOM id applied by `description` (for `aria-describedby`).
pub fn[T] Modal::description_id(self : Modal[T]) -> String {
  self.description_id
}

///|
/// Reactive open flag for this modal.
pub fn[T : Eq] Modal::is_open(self : Modal[T]) -> @rabbita.Val[Bool] {
  self.session.map(s => s is Some(_))
}

///|
/// Reactive active target payload while open (`None` when closed).
pub fn[T : Eq] Modal::target(self : Modal[T]) -> @rabbita.Val[T?] {
  self.session.map(s => s.map(cur => cur.target))
}

///|
/// Open (or retarget) the modal with `target`.
///
/// - Pass `trigger_id` when a button opens the modal so Safari focus quirks
///   still restore focus to that button on close.
/// - Pass `initial_focus_id` to focus a specific descendant after mounting
///   (otherwise native `<dialog>` focusing steps apply).
pub fn[T] Modal::open(
  self : Modal[T],
  target~ : T,
  trigger_id? : String,
  initial_focus_id? : String,
) -> @cmd.Cmd {
  (self.emit)(Open(target~, trigger_id~, initial_focus_id~))
}

///|
/// Close the modal if open, or open it with `target` if closed.
pub fn[T] Modal::toggle(
  self : Modal[T],
  target~ : T,
  trigger_id? : String,
  initial_focus_id? : String,
) -> @cmd.Cmd {
  (self.emit)(Toggle(target~, trigger_id~, initial_focus_id~))
}

///|
/// Close the modal, optionally restoring focus to the automatically captured
/// trigger / previously focused element (defaults to `true`).
pub fn[T] Modal::close(
  self : Modal[T],
  restore_focus~ : Bool = true,
) -> @cmd.Cmd {
  (self.emit)(Close(restore_focus~))
}

///|
/// Build ARIA attributes for a button trigger that opens this modal.
/// Combine with `on_click=modal.open(target~, trigger_id=...)`.
pub fn[T] Modal::trigger_attrs(
  self : Modal[T],
  open~ : Bool,
  attrs? : @html.Attrs,
) -> @html.Attrs {
  let base_attrs = match attrs {
    Some(a) => a.copy()
    None => @html.Attrs::build()
  }
  base_attrs
  .aria_haspopup("dialog")
  .aria_expanded(if open { "true" } else { "false" })
  .aria_controls(self.content_id)
  .data_set("slot", "modal-trigger")
  .data_set("state", if open { "open" } else { "closed" })
}

///|
/// Headless modal root owning a single modal state cell and active-only
/// subscriptions.
///
/// - Pass `on_open_change` to observe open/close transitions.
/// - Pass `on_open_sub` to attach extra subscriptions only while the modal is
///   open. The callback receives a `close` command that closes the modal and
///   restores focus.
pub fn[T : Eq] root(
  id~ : String,
  on_open_change? : (Bool) -> @cmd.Cmd,
  on_open_sub? : (@cmd.Cmd) -> @sub.Sub,
  children~ : (Modal[T]) -> @rabbita.Val[@html.Html],
) -> @rabbita.Val[@html.Html] {
  let content_id = id + "-content"
  let title_id = id + "-title"
  let description_id = id + "-description"
  let latest_rev : Ref[Int32] = Ref(0)
  let focus_target : Ref[ReturnFocus] = Ref(empty_return_focus())
  let backdrop_armed : Ref[Bool] = Ref(false)
  let (model, emit) = @rabbita.create_state(
    initial_model(),
    update=(current, msg, _emit) => {
      update_model(
        content_id~,
        latest_rev~,
        focus_target~,
        backdrop_armed~,
        on_open_change~,
        current,
        msg,
      )
    },
    subscriptions=(current, emit) => {
      match current.session {
        None => @sub.none
        Some(_) => {
          let close_with_focus = emit(Close(restore_focus=true))
          let subs : Array[@sub.Sub] = [
            on_modal_cancel(
              key=content_id + "-cancel",
              content_id~,
              on_cancel=@cmd.Emit(_ => close_with_focus),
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
  let handle : Modal[T] = {
    id,
    content_id,
    title_id,
    description_id,
    session,
    emit,
    backdrop_armed,
  }
  children(handle)
}

///|
fn[T] build_dialog_html(
  modal~ : Modal[T],
  body : @html.Html,
  allow_escape : Bool,
  allow_backdrop : Bool,
  aria_label : String?,
  aria_labelledby : String?,
  aria_describedby : String?,
  class : String?,
  style : Array[String],
  attrs : @html.Attrs?,
) -> @html.Html {
  let content_id = modal.content_id
  let backdrop_armed = modal.backdrop_armed
  let base_attrs = match attrs {
    Some(a) => a.copy()
    None => @html.Attrs::build()
  }
  let base_attrs = match aria_label {
    Some(label_text) => base_attrs.aria_label(label_text)
    None => base_attrs
  }
  let base_attrs = match (aria_label, aria_labelledby) {
    (_, Some(id)) => base_attrs.aria_labelledby(id)
    (None, None) => base_attrs.aria_labelledby(modal.title_id)
    (Some(_), None) => base_attrs
  }
  let base_attrs = match aria_describedby {
    Some(id) => base_attrs.aria_describedby(id)
    None => base_attrs
  }
  let dialog_attrs = base_attrs
    .data_set("slot", "modal-content")
    .data_set("state", "open")
    .on_pointerdown(event => {
      if allow_backdrop {
        arm_backdrop_cmd(content_id~, backdrop_armed~, event)
      } else {
        @cmd.none
      }
    })
    .on_click(event => {
      if allow_backdrop {
        backdrop_click_dismiss_cmd(
          content_id~,
          backdrop_armed~,
          event,
          modal.close(restore_focus=true),
        )
      } else {
        @cmd.none
      }
    })
  @html.dialog(
    id=content_id,
    class?,
    style~,
    closedby=closedby_attr(
      close_on_escape=allow_escape,
      close_on_backdrop=allow_backdrop,
    ),
    on_close=_ => {
      if @dom.document().get_element_by_id(content_id).to_option() is Some(el) &&
        el.to_html_element().bind(h => h.to_html_dialog_element())
        is Some(dialog) &&
        dialog.open() {
        @cmd.none
      } else {
        modal.close(restore_focus=true)
      }
    },
    attrs=dialog_attrs,
    body,
  )
}

///|
/// Top-layer modal `<dialog>` surface mounted only while `modal` is open.
///
/// - Uses `Val::switch_by` so closed modals render `@html.nothing` and tear
///   down any child state cells and subscriptions automatically.
/// - Opens via native `HTMLDialogElement::show_modal` for top-layer stacking,
///   inertness, and `::backdrop`.
/// - Supports reactive `close_on_escape` and `close_on_backdrop` policies so
///   callers can temporarily lock dismissal while an async action is in flight.
/// - Passes a reactive `Val[T]` target into `children`.
pub fn[T : Eq] content(
  modal~ : Modal[T],
  aria_label? : @rabbita.Val[String],
  aria_labelledby? : String,
  aria_describedby? : String,
  close_on_escape~ : @rabbita.Val[Bool] = @rabbita.Val::constant(true),
  close_on_backdrop~ : @rabbita.Val[Bool] = @rabbita.Val::constant(true),
  class? : String,
  style~ : Array[String] = [],
  attrs? : @html.Attrs,
  children~ : (@rabbita.Val[T]) -> @rabbita.Val[@html.Html],
) -> @rabbita.Val[@html.Html] {
  modal.session.switch_by(
    init => {
      match init {
        None => @rabbita.Val::constant(@html.nothing)
        Some(init_sess) => {
          let target_val = modal.session.map(opt => {
            match opt {
              Some(s) => s.target
              None => init_sess.target
            }
          })
          match aria_label {
            Some(label_val) =>
              children(target_val).view4(
                close_on_escape,
                close_on_backdrop,
                label_val,
                (body, allow_escape, allow_backdrop, label_text) => {
                  build_dialog_html(
                    modal~,
                    body,
                    allow_escape,
                    allow_backdrop,
                    Some(label_text),
                    aria_labelledby,
                    aria_describedby,
                    class,
                    style,
                    attrs,
                  )
                },
              )
            None =>
              children(target_val).view3(close_on_escape, close_on_backdrop, (
                body,
                allow_escape,
                allow_backdrop,
              ) => {
                build_dialog_html(
                  modal~,
                  body,
                  allow_escape,
                  allow_backdrop,
                  None,
                  aria_labelledby,
                  aria_describedby,
                  class,
                  style,
                  attrs,
                )
              })
          }
        }
      }
    },
    by=opt => if opt is Some(_) { "1" } else { "0" },
  )
}

///|
/// Header container inside a modal `content`.
pub fn[C : @html.IsChildren] header(
  class? : String,
  style~ : Array[String] = [],
  attrs? : @html.Attrs,
  children : C,
) -> @html.Html {
  let base_attrs = match attrs {
    Some(a) => a.copy()
    None => @html.Attrs::build()
  }
  @html.div(
    class?,
    style~,
    attrs=base_attrs.data_set("slot", "modal-header"),
    children,
  )
}

///|
/// Accessible title heading bound to `modal.title_id()`.
pub fn[T, C : @html.IsChildren] title(
  modal~ : Modal[T],
  class? : String,
  style~ : Array[String] = [],
  attrs? : @html.Attrs,
  children : C,
) -> @html.Html {
  let base_attrs = match attrs {
    Some(a) => a.copy()
    None => @html.Attrs::build()
  }
  @html.h2(
    id=modal.title_id,
    class?,
    style~,
    attrs=base_attrs.data_set("slot", "modal-title"),
    children,
  )
}

///|
/// Accessible description text bound to `modal.description_id()`.
pub fn[T, C : @html.IsChildren] description(
  modal~ : Modal[T],
  class? : String,
  style~ : Array[String] = [],
  attrs? : @html.Attrs,
  children : C,
) -> @html.Html {
  let base_attrs = match attrs {
    Some(a) => a.copy()
    None => @html.Attrs::build()
  }
  @html.p(
    id=modal.description_id,
    class?,
    style~,
    attrs=base_attrs.data_set("slot", "modal-description"),
    children,
  )
}

///|
/// Footer action container inside a modal `content`.
pub fn[C : @html.IsChildren] footer(
  class? : String,
  style~ : Array[String] = [],
  attrs? : @html.Attrs,
  children : C,
) -> @html.Html {
  let base_attrs = match attrs {
    Some(a) => a.copy()
    None => @html.Attrs::build()
  }
  @html.div(
    class?,
    style~,
    attrs=base_attrs.data_set("slot", "modal-footer"),
    children,
  )
}

///|
/// Dismiss button wired to `modal.close(restore_focus=true)`.
///
/// Leave `aria_label` unset for buttons with visible text so assistive
/// technology uses the visible label; pass `aria_label` for icon-only buttons.
pub fn[T, C : @html.IsChildren] close_button(
  modal~ : Modal[T],
  disabled~ : Bool = false,
  aria_label? : String,
  title? : String,
  class? : String,
  style~ : Array[String] = [],
  attrs? : @html.Attrs,
  on_close? : @cmd.Cmd,
  children : C,
) -> @html.Html {
  let base_attrs = match attrs {
    Some(a) => a.copy()
    None => @html.Attrs::build()
  }
  let base_attrs = match aria_label {
    Some(label_text) => base_attrs.aria_label(label_text)
    None => base_attrs
  }
  let click_cmd = if disabled {
    @cmd.none
  } else {
    match on_close {
      Some(extra) => @cmd.batch([extra, modal.close(restore_focus=true)])
      None => modal.close(restore_focus=true)
    }
  }
  @html.button(
    type_="button",
    class?,
    title?,
    style~,
    disabled~,
    attrs=base_attrs.data_set("slot", "modal-close"),
    on_click=click_cmd,
    children,
  )
}
