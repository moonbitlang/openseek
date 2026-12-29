///|
#derive(Eq)
priv enum Operation {
  Idle
  Loading
  Starting(String)
  Waiting(String, @protocol.ConnectorAuthorization)
  Changing(String)
}

///|
#derive(Eq)
struct State {
  rows : @vector.Vector[@protocol.ConnectorInfo]
  loaded : Bool
  operation : Operation
  epoch : Int32
  error : String?
}

///|
pub fn State::empty() -> State {
  {
    rows: @vector.Vector::empty(),
    loaded: false,
    operation: Idle,
    epoch: 0,
    error: None,
  }
}

///|
pub(all) enum Msg {
  Refresh
  Connect(String)
  Disconnect(String)
  Cancel
  Poll(Int32, String, String)
  Received(Int32, String?, @protocol.ConnectorReply)
}

///|
pub(all) enum Target {
  Host(@interop.ChannelId)
  Cloud(String)
}

///|
priv enum Request {
  List
  Connect(String)
  Disconnect(String)
  Poll(String, String)
  Cancel(String, String)
}

///|
fn request(
  emit : @cmd.Emit[Msg],
  operation : Request,
  epoch : Int32,
  target~ : Target,
) -> @cmd.Cmd {
  let (path, command, id, attempt) = match operation {
    List => ("list", None, None, None)
    Connect(id) =>
      ("connect", Some(@commands.connectors_connect), Some(id), None)
    Disconnect(id) =>
      ("disconnect", Some(@commands.connectors_disconnect), Some(id), None)
    Poll(id, attempt) =>
      ("poll", Some(@commands.connectors_poll), Some(id), Some(attempt))
    Cancel(id, attempt) =>
      ("cancel", Some(@commands.connectors_cancel), Some(id), Some(attempt))
  }
  let payload : @protocol.ConnectorRequest = { id: id.unwrap_or(""), attempt, }
  @cmd.perform(reply => emit(Received(epoch, id, reply)), () => {
    try {
      match target {
        Cloud(token) =>
          @json.from_json(
            @cloud_client.request(
              @cloud_client.cloud_origin,
              "/v1/me/connectors/" + path,
              Post,
              token~,
              body=payload.to_json(),
            ),
          )
        Host(channel) =>
          match command {
            None =>
              @interop.bridge_request(
                channel,
                @commands.connectors_list,
                @protocol.NoPayload,
              )
            Some(command) => @interop.bridge_request(channel, command, payload)
          }
      }
    } catch {
      error =>
        {
          connectors: [],
          authorization: None,
          error: Some(@interop.bridge_error_text(error)),
        }
    }
  })
}

///|
pub fn update(
  emit : @cmd.Emit[Msg],
  msg : Msg,
  state : State,
  target~ : Target,
  open_external~ : (String) -> @cmd.Cmd,
) -> (@cmd.Cmd, State) {
  match msg {
    Refresh => {
      if !(state.operation is Idle) {
        return (@cmd.none, state)
      }
      let epoch = state.epoch + 1
      (
        request(emit, List, epoch, target~),
        { ..state, epoch, operation: Loading, error: None, },
      )
    }
    Connect(id) | Disconnect(id) => {
      guard state.operation is Idle else { return (@cmd.none, state) }
      let epoch = state.epoch + 1
      let connecting = msg is Connect(_)
      (
        request(
          emit,
          if connecting {
            Connect(id)
          } else {
            Disconnect(id)
          },
          epoch,
          target~,
        ),
        {
          ..state,
          epoch,
          error: None,
          operation: if connecting {
            Starting(id)
          } else {
            Changing(id)
          },
        },
      )
    }
    Cancel => {
      guard state.operation is Waiting(id, authorization) else {
        return (@cmd.none, state)
      }
      let epoch = state.epoch + 1
      (
        request(emit, Cancel(id, authorization.attempt), epoch, target~),
        { ..state, epoch, operation: Changing(id), error: None, },
      )
    }
    Poll(epoch, id, attempt) => {
      guard epoch == state.epoch && state.operation is Waiting(_, _) else {
        return (@cmd.none, state)
      }
      (request(emit, Poll(id, attempt), epoch, target~), state)
    }
    Received(epoch, id, reply) => {
      guard epoch == state.epoch else { return (@cmd.none, state) }
      if reply.error is Some(error) {
        return (@cmd.none, { ..state, operation: Idle, error: Some(error), })
      }
      let rows = @vector.from_array(reply.connectors)
      if reply.authorization is Some(authorization) && id is Some(id) {
        (
          @cmd.batch([
            @cmd.delay(emit(Poll(epoch, id, authorization.attempt)), 1000),
            if state.operation is Starting(started) && started == id {
              open_external(authorization.url)
            } else {
              @cmd.none
            },
          ]),
          {
            ..state,
            rows,
            loaded: true,
            operation: Waiting(id, authorization),
            error: None,
          },
        )
      } else {
        (
          @cmd.none,
          { ..state, rows, loaded: true, operation: Idle, error: None, },
        )
      }
    }
  }
}

///|
/// Limit an embedded authorization form to one service without changing
/// the account's connector list or its pending authorization.
pub fn State::filter(
  self : State,
  matches : (@protocol.ConnectorInfo) -> Bool,
) -> State {
  { ..self, rows: self.rows.filter(matches), }
}

///|
/// Whether a successful list reply confirms that there are no connectors.
pub fn State::is_empty(self : State) -> Bool {
  self.loaded &&
  self.rows.is_empty() &&
  self.error is None &&
  self.operation is Idle
}
