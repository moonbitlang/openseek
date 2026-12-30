///|
pub fn parse_projects(values : Array[String]) -> Array[@common.Uri] {
  values.map(value => @common.Uri::parse(value, strict=true)) catch {
    _ => []
  }
}

///|
fn load_profiles(
  on_loaded : (Result[@protocol.SshProfiles, String]) -> @cmd.Cmd,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : Result[@protocol.SshProfiles, String] = Ok(
        @interop.bridge_request(
          Local,
          @commands.ssh_profiles,
          @protocol.NoPayload,
        ),
      ) catch {
        error => Err(@interop.bridge_error_text(error))
      }
      scheduler.add(on_loaded(result))
    })
    |> ignore
  })
}

///|
/// The native profile file survives even when the window uses a temporary
/// browser session. Preserve snapshot order as remote registry events arrive.
pub fn save_projects(
  id : String,
  paths : Array[@common.Uri],
  on_failed : (String) -> @cmd.Cmd,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let _ = @interop.bridge_request_in_order(
        Local,
        @commands.ssh_projects_save,
        { id, projects: paths.map(path => path.to_string()), },
      ) catch {
        error => {
          scheduler.add(on_failed(@interop.bridge_error_text(error)))
          return
        }
      }
    })
    |> ignore
  })
}

///|
fn connect_command(
  id : String,
  disconnect~ : Bool = false,
  attempt~ : Int32,
  on_failed : (String, Int32, String) -> @cmd.Cmd,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      try {
        if disconnect {
          ignore(
            @interop.bridge_request(Local, @commands.ssh_disconnect, {
              id,
              attempt,
            }),
          )
        } else {
          ignore(
            @interop.bridge_request(Local, @commands.ssh_connect, {
              id,
              attempt,
            }),
          )
        }
      } catch {
        error =>
          scheduler.add(
            on_failed(id, attempt, @interop.bridge_error_text(error)),
          )
      }
    })
    |> ignore
  })
}

///|
fn save_profile_command(
  profile : @protocol.SshProfile,
  on_done : (Result[@protocol.SshProfile, String]) -> @cmd.Cmd,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : Result[@protocol.SshProfile, String] = try {
        match @interop.bridge_request(Local, @commands.ssh_save, profile) {
          SshSuccess(value) => Ok(@json.from_json(value))
          SshUnsent(message) | SshRefused(message) | SshUnknown(message) =>
            Err(message)
        }
      } catch {
        error => Err(@interop.bridge_error_text(error))
      }
      scheduler.add(on_done(result))
    })
    |> ignore
  })
}

///|
fn remove_host_command(
  id : String,
  on_done : (Result[Unit, String]) -> @cmd.Cmd,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : Result[Unit, String] = try {
        match @interop.bridge_request(Local, @commands.ssh_remove, { id, }) {
          SshSuccess(_) => Ok(())
          SshUnsent(message) | SshRefused(message) | SshUnknown(message) =>
            Err(message)
        }
      } catch {
        error => Err(@interop.bridge_error_text(error))
      }
      scheduler.add(on_done(result))
    })
    |> ignore
  })
}

///|
fn submit_auth_command(
  id : String,
  attempt : Int32,
  auth : Authentication,
  on_failed : (String, Int32, Int32, String) -> @cmd.Cmd,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    let answer : @protocol.SshAuthAnswer = if auth.request.kind == Confirm {
      Accept
    } else {
      Value(take_secret())
    }
    @js.Promise::from_async(() => {
      let response : @protocol.SshAuthResponse = {
        host_id: id,
        attempt,
        epoch: auth.epoch,
        request_id: auth.request.request_id,
        answer,
      }
      let error = try {
        match
          @interop.bridge_request(Local, @commands.ssh_auth_respond, response) {
          SshSuccess(_) => None
          SshUnsent(message) | SshRefused(message) | SshUnknown(message) =>
            Some(message)
        }
      } catch {
        error => Some(@interop.bridge_error_text(error))
      }
      if error is Some(message) {
        scheduler.add(on_failed(id, attempt, auth.request.request_id, message))
      }
    })
    |> ignore
  })
}

///|
fn focus_element(id : String) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if @dom.document().get_element_by_id(id).to_option() is Some(element) &&
        element.to_html_element() is Some(input) {
        input.focus()
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// Secret input lives only in the DOM and the single local command. It never
/// enters the model, message history, profile store, or renderer snapshots.
// language = javascript
extern "js" fn ssh_take_secret() -> String =
  #|() => { if (typeof document === 'undefined') return ''; const input = document.getElementById('ssh-auth-input'); if (!input) return ''; const value = input.value; input.value = ''; return value; }

///|
// language = javascript
extern "js" fn ssh_reset_secret() -> Unit =
  #|() => { if (typeof document === 'undefined') return; const input = document.getElementById('ssh-auth-input'); if (input) { input.value = ''; input.type = 'password'; input.focus(); } else { document.getElementById('ssh-auth-continue')?.focus(); } }

///|
fn take_secret() -> String {
  ssh_take_secret()
}

///|
fn clear_secret_cmd() -> @cmd.Cmd {
  @cmd.custom_cmd(_ => ignore(take_secret()))
}

///|
fn reset_auth_input() -> @cmd.Cmd {
  @cmd.custom_cmd(_ => ssh_reset_secret(), kind=@cmd.after_render)
}
