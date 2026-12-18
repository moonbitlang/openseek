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

///|
priv enum ContextMsg {
  Show(ContextOpen)
  Closed(ContextOpen)
  Invoke(NativeContext, @cmd.Cmd, (@mobile_shell.Outcome) -> Unit)
}

///|
fn native_context_region(
  locale : @rabbita.Val[@i18n.Locale],
  input : @rabbita.Val[ContextInput],
  actions : ContextActions,
) -> @rabbita.Val[@html.Html] {
  let (state, _) = @rabbita.create_state_with_input(
    input=input.map2(locale, (input, locale) => (input, locale)),
    init=(_, _) => ((None : ContextOpen?), @cmd.none),
    update=(state, pair, msg, _) => {
      let (input, _) = pair
      match msg {
        Show(open) => (Some(open), @cmd.none)
        Invoke(menu, command, finish) => {
          guard state == Some(menu.context) else {
            return (state, @cmd.custom_cmd(_ => finish(Rejected)))
          }
          guard menu.input == input && @mobile_shell.allows(ContextMenu) else {
            return (None, @cmd.custom_cmd(_ => finish(Rejected)))
          }
          (None, @cmd.batch([command, @cmd.custom_cmd(_ => finish(Completed))]))
        }
        Closed(open) =>
          (if state == Some(open) { None } else { state }, @cmd.none)
      }
    },
    subscriptions=(state, pair, emit) => {
      let (input, locale) = pair
      let requests = context_subscription(open => emit(Show(open)))
      guard state is Some(context) else { return requests }
      let menu : NativeContext = { input, locale, context, }
      @sub.batch([
        requests,
        @dismiss.on_back("content-context-back", level=TopLayer, _ => {
          emit(Closed(context))
        }),
        @sub.on_resize(_ => emit(Closed(context))),
        menu.subscription(actions, emit),
      ])
    },
  )
  state.view(_ => @html.nothing)
}
