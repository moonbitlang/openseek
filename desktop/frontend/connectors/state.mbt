///|
#derive(Eq)
priv enum Operation {
  Idle
  Loading(cloud~ : Bool)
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
  error : @cloud_client.Failure?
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
  Failed(Int32, @cloud_client.Failure)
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
  fn action(
    path : String,
    command : @commands.Command[
      @protocol.ConnectorRequest,
      @protocol.ConnectorReply,
    ],
    id : String,
    attempt : String?,
  ) -> @cmd.Cmd {
    target.send(emit, epoch, path, command, { id, attempt, }, id~)
  }
  match operation {
    List =>
      target.send(emit, epoch, "list", @commands.connectors_list, NoPayload)
    Connect(id) => action("connect", @commands.connectors_connect, id, None)
    Disconnect(id) =>
      action("disconnect", @commands.connectors_disconnect, id, None)
    Poll(id, attempt) =>
      action("poll", @commands.connectors_poll, id, Some(attempt))
    Cancel(id, attempt) =>
      action("cancel", @commands.connectors_cancel, id, Some(attempt))
  }
}

///|
fn[P : ToJson] Target::send(
  self : Target,
  emit : @cmd.Emit[Msg],
  epoch : Int32,
  path : String,
  command : @commands.Command[P, @protocol.ConnectorReply],
  payload : P,
  id? : String,
) -> @cmd.Cmd {
  @cmd.attempt(
    (result : Result[@protocol.ConnectorReply, Error]) => {
      match result {
        Ok(reply) => emit(Received(epoch, id, reply))
        Err(@cloud_client.RequestError(error)) => emit(Failed(epoch, error))
        Err(error) =>
          emit(Failed(epoch, RemoteMessage(@interop.bridge_error_text(error))))
      }
    },
    () => {
      match self {
        Host(channel) => @interop.bridge_request(channel, command, payload)
        Cloud(token) => {
          async fn fetch() -> Json {
            @cloud_client.request(
              @cloud_client.cloud_origin,
              "/v1/me/connectors/" + path,
              Post,
              token~,
              body=payload.to_json(),
            )
          }
          let data = if id is None {
            @async.with_timeout(
              15_000,
              fetch,
              error=@cloud_client.RequestError(Unreachable),
            )
          } else {
            fetch()
          }
          @json.from_json(data)
        }
      }
    },
  )
}

///|
// Starting an action advances the epoch, superseding the background list.
fn State::can_change(self : State) -> Bool {
  self.operation is Idle ||
  (self.operation is Loading(cloud=true) && !self.rows.is_empty())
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
        {
          ..state,
          epoch,
          operation: Loading(cloud=target is Cloud(_)),
          error: None,
        },
      )
    }
    Connect(id) | Disconnect(id) => {
      guard state.can_change() else { return (@cmd.none, state) }
      let epoch = state.epoch + 1
      let (operation, progress) : (Request, Operation) = if msg is Connect(_) {
        (Connect(id), Starting(id))
      } else {
        (Disconnect(id), Changing(id))
      }
      (
        request(emit, operation, epoch, target~),
        { ..state, epoch, error: None, operation: progress, },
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
    Failed(epoch, error) => {
      guard epoch == state.epoch else { return (@cmd.none, state) }
      (@cmd.none, { ..state, operation: Idle, error: Some(error), })
    }
    Received(epoch, id, reply) => {
      guard epoch == state.epoch else { return (@cmd.none, state) }
      if reply.error is Some(error) {
        return (
          @cmd.none,
          { ..state, operation: Idle, error: Some(RemoteMessage(error)), },
        )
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
