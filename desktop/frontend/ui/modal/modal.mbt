///|
/// Context handle passed into a mounted controlled modal's `children`.
///
/// Provides consistent accessible IDs (`title_id`, `description_id`) and the
/// modal's `close()` dismissal command for subparts like `title`,
/// `description`, and `close_button`.
struct Modal {
  id : String
  title_id : String
  description_id : String
  on_close : @cmd.Cmd
}

///|
/// Return the DOM id of the `<dialog>` element.
pub fn Modal::id(self : Modal) -> String {
  self.id
}

///|
/// Return the DOM id applied by `title` (for `aria-labelledby`).
pub fn Modal::title_id(self : Modal) -> String {
  self.title_id
}

///|
/// Return the DOM id applied by `description` (for `aria-describedby`).
pub fn Modal::description_id(self : Modal) -> String {
  self.description_id
}

///|
/// Return the dismissal command passed to `view`.
pub fn Modal::close(self : Modal) -> @cmd.Cmd {
  self.on_close
}

///|
fn build_dialog_html(
  modal~ : Modal,
  backdrop_emit~ : @cmd.Emit[BackdropMsg],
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
  let content_id = modal.id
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
    .tabindex(-1)
    .data_set("slot", "modal-content")
    .data_set("state", "open")
    .on_pointerdown(event => {
      if allow_backdrop {
        backdrop_event_cmd(content_id~, event, outside => {
          backdrop_emit(PointerDown(outside))
        })
      } else {
        @cmd.none
      }
    })
    .on_click(event => {
      if allow_backdrop {
        backdrop_event_cmd(content_id~, event, outside => {
          backdrop_emit(Click(outside))
        })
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
        modal.on_close
      }
    },
    attrs=dialog_attrs,
    body,
  )
}

///|
/// Controlled top-layer modal `<dialog>` surface mounted only while `target`
/// is `Some(_)`.
///
/// - Uses `Val::switch_by` so closed modals render `@html.nothing` and tear
///   down any child state cells and subscriptions automatically.
/// - Opens via native `HTMLDialogElement::show_modal` for top-layer stacking,
///   inertness, and `::backdrop`, and automatically captures and restores focus
///   across open/close transitions.
/// - Intercepts Escape (`cancel`) and pointerdown-armed backdrop clicks,
///   routing them to `on_close` while respecting reactive `close_on_escape` and
///   `close_on_backdrop` policies.
/// - Pass `on_open_sub` to attach extra subscriptions only while open (for
///   example `@dismiss.on_back`).
pub fn[T : Eq] view(
  id~ : String,
  target~ : @rabbita.Val[T?],
  on_close~ : @cmd.Cmd,
  trigger_id? : String,
  initial_focus_id? : String,
  restore_focus~ : Bool = true,
  aria_label? : @rabbita.Val[String],
  aria_labelledby? : String,
  aria_describedby? : String,
  close_on_escape~ : @rabbita.Val[Bool] = @rabbita.Val::constant(true),
  close_on_backdrop~ : @rabbita.Val[Bool] = @rabbita.Val::constant(true),
  on_open_sub? : (@cmd.Cmd) -> @sub.Sub,
  class? : String,
  style~ : Array[String] = [],
  attrs? : @html.Attrs,
  children~ : (Modal, @rabbita.Val[T]) -> @rabbita.Val[@html.Html],
) -> @rabbita.Val[@html.Html] {
  let modal : Modal = {
    id,
    title_id: id + "-title",
    description_id: id + "-description",
    on_close,
  }
  let focus_target : Ref[ReturnFocus] = Ref(empty_return_focus())
  target.switch_by(
    init => {
      match init {
        None => {
          if focus_target.val.is_empty() {
            return @rabbita.Val::constant(@html.nothing)
          }
          let (closed, _) = @rabbita.create_state_with_init(
            init=(_ : @cmd.Emit[Unit]) => {
              (
                (),
                restore_focus_cmd(
                  content_id=id,
                  focus_target~,
                  restore=restore_focus,
                ),
              )
            },
            update=(s, _, _) => (s, @cmd.none),
          )
          closed.map(_ => @html.nothing)
        }
        Some(init_target) => {
          let focus_guard = FocusGuard::new()
          let (mounted, backdrop_emit) = @rabbita.create_state_with_init(
            init=(_ : @cmd.Emit[BackdropMsg]) => {
              (
                false,
                @cmd.batch([
                  capture_return_focus_cmd(
                    content_id=id,
                    focus_target~,
                    trigger_id~,
                  ),
                  open_modal_cmd(content_id=id, initial_focus_id~, focus_guard~),
                ]),
              )
            },
            update=(armed, msg, _) => {
              let (next_armed, dismiss) = update_backdrop(armed, msg)
              (next_armed, if dismiss { on_close } else { @cmd.none })
            },
            subscriptions=(_, emit) => {
              let subs : Array[@sub.Sub] = [
                on_modal_cancel(
                  key=id + "-cancel",
                  content_id=id,
                  on_cancel=@cmd.Emit(_ => emit(Cancel)),
                ),
                on_modal_focus_guard(key=id + "-focus-guard", focus_guard~),
              ]
              if on_open_sub is Some(extra) {
                subs.push(extra(on_close))
              }
              @sub.batch(subs)
            },
          )
          let target_val = target.map(opt => opt.unwrap_or(init_target))
          let dialog_html = match aria_label {
            Some(label_val) =>
              children(modal, target_val).view4(
                close_on_escape,
                close_on_backdrop,
                label_val,
                (body, allow_escape, allow_backdrop, label_text) => {
                  build_dialog_html(
                    modal~,
                    backdrop_emit~,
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
              children(modal, target_val).view3(
                close_on_escape,
                close_on_backdrop,
                (body, allow_escape, allow_backdrop) => {
                  build_dialog_html(
                    modal~,
                    backdrop_emit~,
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
                },
              )
          }
          mounted.map(_ => ()).map2(dialog_html, (_, html) => html)
        }
      }
    },
    by=opt => if opt is Some(_) { "1" } else { "0" },
  )
}

///|
/// Header container inside a modal `view`.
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
pub fn[C : @html.IsChildren] title(
  modal~ : Modal,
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
pub fn[C : @html.IsChildren] description(
  modal~ : Modal,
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
/// Footer action container inside a modal `view`.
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
/// Dismiss button wired to `modal.close()`.
///
/// Leave `aria_label` unset for buttons with visible text so assistive
/// technology uses the visible label; pass `aria_label` for icon-only buttons.
pub fn[C : @html.IsChildren] close_button(
  modal~ : Modal,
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
      Some(extra) => @cmd.batch([extra, modal.on_close])
      None => modal.on_close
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
