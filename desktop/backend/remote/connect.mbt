// The relay connector: the host's only outward face. It keeps one control
// WebSocket registered with the relay and dials one data WebSocket back per
// browser client the relay announces; each data connection is served by the
// same dispatcher the desktop bridge feeds (docs/remote-protocol.md).

///|
priv suberror ConnectorError {
  ConnectorError(String)
}

///|
impl Show for ConnectorError with fn output(self, logger) {
  match self {
    ConnectorError(message) => logger.write_string(message)
  }
}

///|
/// The relay rejected this token — terminal for the config, unlike every
/// transient failure the retry loop absorbs.
priv suberror RegistrationRefused {
  RegistrationRefused(String)
}

///|
const ReconnectInitialDelayMs = 3_000

///|
const ReconnectMaxDelayMs = 60_000

///|
/// Exponential backoff base for consecutive relay connection failures:
/// 3s, 6s, 12s, 24s, 48s, capped at 60s.
fn reconnect_base_delay_ms(failures : Int32) -> Int32 {
  let shift = failures.clamp(min=0, max=5)
  let scaled = ReconnectInitialDelayMs << shift
  if scaled > ReconnectMaxDelayMs {
    ReconnectMaxDelayMs
  } else {
    scaled
  }
}

///|
/// Equal jitter in `[base / 2, base]` so simultaneous disconnects (such as a
/// relay deploy) spread retries across a window instead of retrying in
/// lockstep, while staying bounded by `ReconnectMaxDelayMs`.
fn reconnect_delay_ms(failures : Int32, sample : UInt32) -> Int32 {
  let base = reconnect_base_delay_ms(failures)
  let half = base / 2
  let spread = base - half
  let jitter = (sample % (spread.reinterpret_as_uint() + 1U)).reinterpret_as_int()
  half + jitter
}

///|
fn next_reconnect_delay_ms(failures : Int32) -> Int32 {
  match @entropy.random_bytes(4) {
    Some(bytes) => {
      let sample = (bytes[0].to_uint() << 24) |
        (bytes[1].to_uint() << 16) |
        (bytes[2].to_uint() << 8) |
        bytes[3].to_uint()
      reconnect_delay_ms(failures, sample)
    }
    None => reconnect_base_delay_ms(failures)
  }
}

///|
/// Keep one control connection registered, retrying transient failures
/// forever. Returns only on a terminal `fail` control frame — the relay
/// rejected this token — with the relay's message; `RelayActor::run` decides
/// what that means.
async fn RelayActor::run_connector(
  self : RelayActor,
  config : @auth.ConnectorConfig,
) -> String {
  let mut consecutive_failures = 0
  for ;; {
    self.connect_once(config, on_registered=() => consecutive_failures = 0) catch {
      RegistrationRefused(message) => {
        self.dropped()
        return message
      }
      error =>
        if @xlog.warn(category="remote") is Some(event) {
          event
          ..write_object_begin()
          ..write_object_field("message", "relay connection lost")
          ..write_object_field("error", "\{error}")
          .write_object_end()
        }
    }
    self.dropped()
    let delay_ms = next_reconnect_delay_ms(consecutive_failures)
    consecutive_failures += 1
    @async.sleep(delay_ms)
  }
}

///|
/// One control session: register, then serve `open` announcements until the
/// connection drops, which raises out of here for `run_connector` to retry.
async fn RelayActor::connect_once(
  self : RelayActor,
  config : @auth.ConnectorConfig,
  on_registered? : () -> Unit,
) -> Unit {
  let control = @websocket.Conn::connect(config.relay_url)
  defer control.close()
  control.send_text(
    (
      Register(token=config.device_token, name=config.device_name) :
      @tunnel.Frame).encode(),
  )
  guard @tunnel.Frame::decode(control.recv().text.read_all()) is Some(frame) else {
    raise ConnectorError("relay sent an undecodable control frame")
  }
  let device = match frame {
    Registered(device~) => device
    Fail(message~) => raise RegistrationRefused(message)
    Register(..) | Open(..) | Notify(_) =>
      raise ConnectorError("relay broke the control protocol")
  }
  self.registered(device)
  if on_registered is Some(callback) {
    callback()
  }
  // Push triggers go out on this control socket while it stays registered.
  // Subscribing and reading the seed share one non-suspending turn, so no
  // event falls between them; a trigger raised while the tunnel is down is
  // simply not pushed, like a banner nobody is there to see.
  let triggers : @async.Queue[@protocol.Notification] = Queue(
    kind=Blocking(256),
  )
  let subscription = self.state.subscribe(
    triggers,
    map=notification => {
      if push_relevant(notification) {
        Some(notification)
      } else {
        None
      }
    },
    on_lag=subscription => {
      // Only a stalled control socket lets this fill; its connection is
      // about to fail and reconnect with a fresh subscription.
      if @xlog.warn(category="remote") is Some(event) {
        event
        ..write_object_begin()
        ..write_object_field("event", "hub_subscription_lagged")
        ..write_object_field("transport", "push")
        .write_object_end()
      }
      subscription.close()
    },
  )
  defer subscription.close()
  let notifier = PushNotifier(self.state.runs())
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      for ;; {
        @async.sleep(PingIntervalMs)
        control.ping()
      }
    })
    // The socket serializes its own writes, so these frames never
    // interleave with pings.
    group.spawn_bg(() => {
      for ;; {
        for event in notifier.observe(triggers.get()) {
          control.send_text((Notify(event) : @tunnel.Frame).encode())
        }
      }
    })
    for ;; {
      guard @tunnel.Frame::decode(control.recv().text.read_all()) is Some(frame) else {
        raise ConnectorError("relay sent an undecodable control frame")
      }
      match frame {
        // One task per client: a data connection that fails (or a client
        // that misbehaves) never touches the control channel or the other
        // clients.
        Open(stream~) =>
          group.spawn_bg(allow_failure=true, () => {
            WsClientActor(self.state).run(data_url(config.relay_url, stream))
          })
        // A mid-session fail is the relay revoking this registration —
        // terminal like a refused one.
        Fail(message~) => raise RegistrationRefused(message)
        Registered(..) | Register(..) | Notify(_) =>
          raise ConnectorError("relay broke the control protocol")
      }
    }
  })
}

///|
/// The data WebSocket for one announced stream: the control URL with the
/// stream id appended (`…/tunnel` → `…/tunnel/<stream>`).
fn data_url(relay_url : String, stream : String) -> String {
  match relay_url.strip_suffix("/") {
    Some(base) => "\{base}/\{stream}"
    None => "\{relay_url}/\{stream}"
  }
}
