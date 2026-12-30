// The desktop window's injected Proton connection. Proton installs the whole
// `__MoonBit__` runtime — the request API, the extension events, and the
// application events — synchronously when the page's V8 context is created,
// before any page script runs. Installation therefore checks the surface
// exactly once: a page that lacks it was never granted the bridge, and no
// amount of waiting would change that.

///|
priv struct LocalBridgeSub {
  mut dispatch : @cmd.Emit[Event]
  mut active : Bool
  unsubscribers : Array[@js.Value]
}

///|
fn LocalBridgeSub::LocalBridgeSub(
  dispatch : @cmd.Emit[Event],
) -> LocalBridgeSub {
  { dispatch, active: true, unsubscribers: [], }
}

///|
const LocalBridgeKey = "host-bridge:local"

///|
/// Wire this connection's events and attach to the host, or report the
/// bridge unavailable right away when the page has no complete runtime.
fn LocalBridgeSub::install(self : LocalBridgeSub) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    guard self.active else { return }
    guard @interop.openseek_api() is Some(request_api) &&
      @interop.moonbit_bridge_root() is Some(root) &&
      @interop.js_prop(root, "events") is Some(extension_events) &&
      @interop.js_prop(root, "app") is Some(application_events) &&
      @interop.js_prop(request_api, "host.connect") is Some(_) &&
      @interop.js_prop(request_api, "agent.start") is Some(_) &&
      @interop.js_prop(extension_events, "on") is Some(_) &&
      @interop.js_prop(application_events, "on") is Some(_) else {
      scheduler.add(
        (self.dispatch)(
          Unavailable(
            channel=@interop.ChannelId::Local,
            message="Bridge unavailable",
          ),
        ),
      )
      return
    }
    self.wire(scheduler, extension_events, application_events)
    self.open_host_connection(scheduler, request_api)
  })
}

///|
/// Attach this page to the host's app-lifetime notification actor. The call
/// resolves after the actor emits its readiness event.
fn LocalBridgeSub::open_host_connection(
  self : LocalBridgeSub,
  scheduler : &@cmd.Scheduler,
  api : @js.Value,
) -> Unit {
  @js.Promise::from_async(() => {
    let _ : @js.Value = @interop.js_method_promise(
      api,
      "host.connect",
      @js.Object::new().to_value(),
    ).wait() catch {
      error => {
        guard self.active else { return }
        scheduler.add(
          (self.dispatch)(
            Unavailable(
              channel=@interop.ChannelId::Local,
              message=@interop.bridge_error_text(error),
            ),
          ),
        )
        return
      }
    }
  })
  |> ignore
}

///|
/// Register one injected event listener and retain its unsubscribe function
/// for this connection's unload boundary.
fn LocalBridgeSub::subscribe(
  self : LocalBridgeSub,
  events : @js.Value,
  name : String,
  handler : (@js.Value) -> Unit,
) -> Unit {
  let unsubscribe : @js.Value = events.apply_with_string("on", [
    @js.Value::cast_from(name),
    @js.Value::cast_from(handler),
  ])
  self.unsubscribers.push(unsubscribe)
}

///|
/// Decode a Proton event's structured-clone payload back into JSON fields.
/// A payload-less event reads as empty fields; malformed values are dropped.
fn event_payload(event : @js.Value) -> Map[String, Json]? {
  guard @interop.js_prop(event, "payload") is Some(payload) else {
    return Some(Map([]))
  }
  let json = payload.to_json() catch { _ => return None }
  guard json is Object(fields) else { return None }
  Some(fields)
}

///|
fn LocalBridgeSub::wire(
  self : LocalBridgeSub,
  scheduler : &@cmd.Scheduler,
  extension_events : @js.Value,
  application_events : @js.Value,
) -> Unit {
  // Proton needs one listener per notification kind, so the listeners derive
  // directly from the shared catalog.
  for kind_ in @protocol.NotificationKind::all() {
    let method_ = kind_.wire_name()
    let handler = (event : @js.Value) => {
      guard event_payload(event) is Some(payload) &&
        @protocol.Notification::from_wire(method_, Json(payload))
        is Some(notification) else {
        return
      }
      scheduler.add(
        (self.dispatch)(
          Notification(channel=@interop.ChannelId::Local, notification~),
        ),
      )
    }
    self.subscribe(extension_events, "openseek." + method_, handler)
  }
  self.subscribe(extension_events, "openseek.app.system_appearance_changed", _ => {
    scheduler.add((self.dispatch)(SystemAppearanceChanged))
  })
  // Native browser-view events are intentionally window-local rather than
  // shared protocol notifications. Decode the shared payload before dispatch;
  // unknown kinds and malformed events never enter the application's model.
  self.subscribe(extension_events, "openseek.browser.event", event => {
    guard event_payload(event) is Some(fields) else { return }
    let payload : @protocol.BrowserEventPayload = @json.from_json(Json(fields)) catch {
      _ => return
    }
    scheduler.add((self.dispatch)(BrowserEvent(payload~)))
  })
  // Application events use `__MoonBit__.app.on`; keep their command id typed
  // while leaving command policy to the parent frontend.
  self.subscribe(application_events, "menu.command", event => {
    guard event_payload(event) is Some(payload) &&
      payload.get("command_id") is Some(String(command_id)) else {
      return
    }
    scheduler.add((self.dispatch)(MenuCommand(command_id~)))
  })
  // The payload is a local run ID or an account-scoped Cloud conversation key.
  self.subscribe(extension_events, "notification.click", event => {
    guard event_payload(event) is Some(payload) &&
      payload.get("payload") is Some(String(run_id)) &&
      !run_id.is_empty() else {
      return
    }
    scheduler.add((self.dispatch)(NotificationClicked(run_id~)))
  })
}

///|
fn LocalBridgeSub::update_dispatch(
  self : LocalBridgeSub,
  dispatch : @cmd.Emit[Event],
) -> Unit {
  self.dispatch = dispatch
}

///|
/// Retire every Proton listener and make a still-pending attach harmless.
fn LocalBridgeSub::unload(self : LocalBridgeSub) -> Unit {
  self.active = false
  for unsubscribe in self.unsubscribers {
    let _ : @js.Value = unsubscribe.apply(([] : FixedArray[@js.Value]))
  }
}

///|
const SshEventsKey = "host-bridge:ssh-events"

///|
priv struct SshEventsSub {
  mut dispatch : @cmd.Emit[@protocol.SshEvent]
  mut unsubscribe : @js.Value?
}

///|
fn SshEventsSub::SshEventsSub(
  dispatch : @cmd.Emit[@protocol.SshEvent],
) -> SshEventsSub {
  { dispatch, unsubscribe: None, }
}

///|
fn SshEventsSub::install(
  self : SshEventsSub,
  scheduler : &@cmd.Scheduler,
) -> Unit {
  guard @interop.moonbit_bridge_root() is Some(root) &&
    @interop.js_prop(root, "events") is Some(extension_events) &&
    @interop.js_prop(extension_events, "on") is Some(_) else {
    return
  }
  let handler = (event : @js.Value) => {
    guard event_payload(event) is Some(fields) else { return }
    let payload : @protocol.SshEvent = @json.from_json(Json(fields)) catch {
      _ => return
    }
    scheduler.add((self.dispatch)(payload))
  }
  let unsubscribe : @js.Value = extension_events.apply_with_string("on", [
    @js.Value::cast_from("openseek.ssh.event"),
    @js.Value::cast_from(handler),
  ])
  self.unsubscribe = Some(unsubscribe)
}

///|
fn SshEventsSub::update_dispatch(
  self : SshEventsSub,
  dispatch : @cmd.Emit[@protocol.SshEvent],
) -> Unit {
  self.dispatch = dispatch
}

///|
fn SshEventsSub::unload(self : SshEventsSub) -> Unit {
  if self.unsubscribe is Some(unsubscribe) {
    self.unsubscribe = None
    let _ : @js.Value = unsubscribe.apply(([] : FixedArray[@js.Value]))
  }
}
