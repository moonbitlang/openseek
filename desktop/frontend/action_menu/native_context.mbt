///|
#derive(Eq)
priv struct NativeContext {
  input : ContextInput
  locale : @i18n.Locale
  context : ContextOpen
}

///|
priv suberror NativeContextUpdate {
  NativeContextUpdate(NativeContext)
}

///|
/// A tap consumes the menu token. The shared component still checks the
/// active conversation before it runs a command or acknowledges a copy.
fn NativeContext::subscription(
  self : NativeContext,
  actions : ContextActions,
  emit : @cmd.Emit[ContextMsg],
) -> @sub.Sub {
  @sub.custom_sub("native-content-context", Local, NativeContextUpdate(self), (
    payload,
    scheduler,
  ) => {
    guard payload is NativeContextUpdate(initial) else { return None }
    let mut current = initial
    let mut token : String? = None
    let mut form : @mobile_shell.Form[@cmd.Cmd] = @mobile_shell.Form::new()
    fn close() {
      token = None
      @mobile_shell.state(ContextMenu, Json::null())
    }
    fn show() {
      let { input, locale, context, } = current
      guard context_definition(locale~, input, context.request, actions)
        is Some(menu) else {
        scheduler.add(emit(Closed(context)))
        return
      }
      form = @mobile_shell.Form::new()
      for i, entry in menu.entries {
        if entry is Action(item) {
          form.items.push(
            form.control(
              "item:\{i}",
              item.label,
              item.command,
              enabled=item.enabled,
            ),
          )
        }
      }
      let id = @uuid.mint()
      token = Some(id)
      // A UIKit tap does not grant the Web document clipboard access.
      // Let the host copy the visible target after this token is accepted.
      @mobile_shell.state(ContextMenu, {
        "token": id,
        "title": menu.text,
        "copy": form.control("copy", menu.copy_label, @cmd.none),
        "items": form.items,
      })
    }
    let stop = @mobile_shell.context_menu.bind(
      (control, finish) => {
        guard token == Some(control.token) else { return false }
        let command = if control.id == "cancel" {
          @cmd.none
        } else {
          guard form.resolve(control.id, None) is Some(command) else {
            return false
          }
          command
        }
        close()
        scheduler.add(emit(Invoke(current, command, finish)))
        true
      },
      on_visibility=visible => {
        if visible {
          show()
        } else {
          close()
          scheduler.add(emit(Closed(current.context)))
        }
      },
    )
    Some({
      unload: _ => {
        stop()
        close()
      },
      update_tagger: payload => {
        if payload is NativeContextUpdate(next) && next != current {
          current = next
          if token is Some(_) {
            show()
          }
        }
      },
    })
  })
}
