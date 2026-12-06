// OpenAI (ChatGPT) account status mirror and host RPCs.

///|
#derive(Eq)
priv struct OpenAIOAuthState {
  loaded : Bool
  signed_in : Bool
  account_id : String?
  email : String?
  plan_type : String?
  login_in_progress : Bool
  authorize_url : String?
  loopback_listening : Bool
  models : Array[@protocol.OpenAIOAuthModelInfo]
  models_error : String?
  last_error : String?
  busy : Bool
}

///|
fn OpenAIOAuthState::empty() -> OpenAIOAuthState {
  {
    loaded: false,
    signed_in: false,
    account_id: None,
    email: None,
    plan_type: None,
    login_in_progress: false,
    authorize_url: None,
    loopback_listening: false,
    models: [],
    models_error: None,
    last_error: None,
    busy: false,
  }
}

///|
fn OpenAIOAuthState::from_status(
  payload : @protocol.OpenAIOAuthStatusPayload,
) -> OpenAIOAuthState {
  {
    loaded: true,
    signed_in: payload.signed_in,
    account_id: payload.account_id,
    email: payload.email,
    plan_type: payload.plan_type,
    login_in_progress: payload.login_in_progress,
    authorize_url: payload.authorize_url,
    loopback_listening: payload.loopback_listening,
    models: payload.models,
    models_error: payload.models_error,
    last_error: payload.last_error,
    busy: false,
  }
}

///|
const OpenAIOAuthDefaultWindow : Int32 = 400_000

///|
fn openai_oauth_engine_model(
  info : @protocol.OpenAIOAuthModelInfo,
) -> @deepseek.Model {
  @deepseek.Custom(
    info.slug,
    context_window=info.context_window.unwrap_or(OpenAIOAuthDefaultWindow),
  )
}

///|
fn find_openai_oauth_model(
  models : Array[@protocol.OpenAIOAuthModelInfo],
  model : @deepseek.Model,
) -> @protocol.OpenAIOAuthModelInfo? {
  let target = model.to_string()
  models.iter().find_first(entry => entry.slug == target)
}

///|
fn fetch_openai_oauth_status(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  connection_generation : Int32,
  request_generation : Int32,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel,
        @commands.openai_auth_status,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              OpenAIOAuthActionFailed(
                @interop.bridge_error_text(error),
                connection_generation~,
                request_generation~,
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          OpenAIOAuthStatusLoaded(
            reply,
            connection_generation=Some(connection_generation),
            request_generation=Some(request_generation),
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
fn start_openai_oauth_login(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  connection_generation : Int32,
  request_generation : Int32,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel,
        @commands.openai_auth_login_start,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              OpenAIOAuthActionFailed(
                @interop.bridge_error_text(error),
                connection_generation~,
                request_generation~,
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          OpenAIOAuthStatusLoaded(
            reply,
            connection_generation=Some(connection_generation),
            request_generation=Some(request_generation),
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
fn submit_openai_oauth_callback(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  input : String,
  connection_generation : Int32,
  request_generation : Int32,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel,
        @commands.openai_auth_login_submit_callback,
        { input, },
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              OpenAIOAuthActionFailed(
                @interop.bridge_error_text(error),
                connection_generation~,
                request_generation~,
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          OpenAIOAuthStatusLoaded(
            reply,
            connection_generation=Some(connection_generation),
            request_generation=Some(request_generation),
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
fn cancel_openai_oauth_login(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  connection_generation : Int32,
  request_generation : Int32,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel,
        @commands.openai_auth_login_cancel,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              OpenAIOAuthActionFailed(
                @interop.bridge_error_text(error),
                connection_generation~,
                request_generation~,
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          OpenAIOAuthStatusLoaded(
            reply,
            connection_generation=Some(connection_generation),
            request_generation=Some(request_generation),
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
fn logout_openai_oauth(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  connection_generation : Int32,
  request_generation : Int32,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel,
        @commands.openai_auth_logout,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              OpenAIOAuthActionFailed(
                @interop.bridge_error_text(error),
                connection_generation~,
                request_generation~,
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          OpenAIOAuthStatusLoaded(
            reply,
            connection_generation=Some(connection_generation),
            request_generation=Some(request_generation),
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
fn refresh_openai_oauth_models(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  connection_generation : Int32,
  request_generation : Int32,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel,
        @commands.openai_auth_models_refresh,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              OpenAIOAuthActionFailed(
                @interop.bridge_error_text(error),
                connection_generation~,
                request_generation~,
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          OpenAIOAuthStatusLoaded(
            reply,
            connection_generation=Some(connection_generation),
            request_generation=Some(request_generation),
          ),
        ),
      )
    })
    |> ignore
  })
}
