// Deliberate exports whose consumers live outside this workspace (see
// shrink_package.md): the window host in `desktop/app` is a sibling module with
// its own `moon.work`, so `moon ide analyze` run from the repository root never
// sees its uses. Each block below names the caller that needs it.

///|
/// Raised by this package's commands. `pub(all)` because the window host
/// raises it itself for an unknown saved host
/// (`desktop/app/internal/extension/extension.mbt`).
pub(all) suberror SshError {
  SshError(String)
}

///|
/// Askpass helper entry point. The signed host executable re-executes itself
/// as OpenSSH's helper and enters here before argument parsing, logging, shell
/// probing, or window creation (`desktop/app/main.mbt`). stdout belongs
/// exclusively to OpenSSH askpass.
pub async fn askpass_main() -> Unit {
  let result = try {
    guard @env.get_env_var("SEEKMOON_ASKPASS_ADDRESS") is Some(address) &&
      @env.get_env_var("SEEKMOON_ASKPASS_TOKEN") is Some(token) &&
      @env.args() is [_, prompt, ..] else {
      raise SshError("Missing askpass owner")
    }
    let socket = @socket.Tcp::connect(@socket.Addr::parse(address))
    defer socket.close()
    let request : Json = {
      "token": token,
      "prompt": prompt,
      "hint": @env.get_env_var("SSH_ASKPASS_PROMPT").unwrap_or(""),
    }
    socket.write(@utf8.encode(request.stringify() + "\n"))
    match auth_frame(socket) {
      { "action": "value", "value": String(value), .. } => {
        @stdio.stdout.text.write(value + "\n")
        true
      }
      { "action": "accept", .. } => {
        @stdio.stdout.text.write("yes\n")
        true
      }
      _ => false
    }
  } catch {
    _ => false
  }
  if !result {
    @env.exit(1)
  }
}

///|
/// Saved host profiles. The window host reads them for connect commands and
/// for the `ssh.profiles` endpoint
/// (`desktop/app/internal/extension/extension.mbt`); this package's blackbox
/// test (`command_test.mbt`) drives the same store.
pub async fn profiles() -> @protocol.SshProfiles {
  let text = @fs.read_text(profile_path()) catch {
    @os_error.OsError(NotFound, ..) => return { hosts: [], }
    error => raise error
  }
  @json.from_json(@json.parse(text))
}

///|
/// Create or update one host profile. The `ssh.save` endpoint serves it
/// (`desktop/app/internal/extension/extension.mbt`).
pub async fn save(profile : @protocol.SshProfile) -> @protocol.SshProfile {
  profile_write_lock.acquire()
  defer profile_write_lock.release()
  ignore(arguments(profile.command))
  let id = if profile.id.is_empty() {
    "ssh-\{@uuid.mint()}"
  } else {
    profile.id
  }
  let current = profiles()
  // Renaming a profile must not overwrite a newer project snapshot with the
  // frontend's old copy. Only remember_projects writes this cache.
  let existing = current.hosts.iter().find_first(host => host.id == id)
  let profile = {
    ..profile,
    id,
    projects: existing.bind(host => host.projects),
  }
  let hosts = current.hosts.map(host => {
    if host.id == id {
      profile
    } else {
      host
    }
  })
  if existing is None {
    hosts.push(profile)
  }
  save_profiles(hosts)
  profile
}

///|
/// Forget only the local connection profile; remote data is untouched. Host
/// removal calls it before retiring the route
/// (`desktop/app/internal/extension/ssh.mbt`).
pub async fn remove(id : String) -> Unit {
  profile_write_lock.acquire()
  defer profile_write_lock.release()
  let current = profiles()
  if current.hosts.any(host => host.id == id) {
    save_profiles(current.hosts.filter(host => host.id != id))
  }
}

///|
/// Cache a host's project list for the sidebar. The `ssh.projects.save`
/// endpoint serves it (`desktop/app/internal/extension/extension.mbt`).
pub async fn remember_projects(snapshot : @protocol.SshProjects) -> Unit {
  profile_write_lock.acquire()
  defer profile_write_lock.release()
  let current = profiles()
  // A late registry response cannot recreate a profile removed meanwhile.
  guard current.hosts.any(host => host.id == snapshot.id) else { return }
  save_profiles(
    current.hosts.map(host => {
      if host.id == snapshot.id {
        { ..host, projects: Some(snapshot.projects), }
      } else {
        host
      }
    }),
  )
}

///|
/// One attempt at reaching a saved host. The window host keys its routes by
/// profile id and reports `epoch`/`attempt` back to the frontend
/// (`desktop/app/internal/extension/extension.mbt`).
pub struct Connection {
  profile : @protocol.SshProfile
  attempt : Int32
  epoch : Int32
  priv stop : @async.Queue[Unit]
  priv askpass : String?
  priv mut closed : Bool
  priv mut rejected : Bool
  priv mut waiter : AuthWaiter?
  priv mut rpc : @jsonrpc.Client?
}

///|
/// A fresh, unconnected attempt. The window host constructs one per connect
/// command, with the attempt identity and the askpass helper path it owns
/// (`desktop/app/internal/extension/extension.mbt`).
pub fn Connection::Connection(
  profile : @protocol.SshProfile,
  epoch : Int32,
  attempt~ : Int32 = 0,
  askpass~ : String? = None,
) -> Connection {
  {
    profile,
    epoch,
    attempt,
    askpass,
    stop: Queue(kind=Blocking(1)),
    closed: false,
    rejected: false,
    waiter: None,
    rpc: None,
  }
}

///|
/// Whether this attempt is still live. A duplicate connect reuses an active
/// route instead of reconnecting
/// (`desktop/app/internal/extension/extension.mbt`).
pub fn Connection::active(self : Connection) -> Bool {
  !self.closed
}

///|
/// Retire the attempt: stop the bootstrap, cancel a pending helper, and close
/// the RPC socket. Window reload, disconnect and host removal all close routes
/// (`desktop/app/internal/extension/extension.mbt`,
/// `desktop/app/internal/extension/ssh.mbt`).
pub fn Connection::close(self : Connection) -> Unit {
  self.closed = true
  ignore(self.stop.try_put(())) catch {
    _ => ()
  }
  if self.waiter is Some(waiter) {
    self.waiter = None
    ignore(waiter.answer.try_put(@protocol.Cancel)) catch {
      _ => ()
    }
  }
  if self.rpc is Some(rpc) {
    rpc.close()
  }
  self.rpc = None
}

///|
/// Forward one frontend request to the remote app-server. The `ssh.request`
/// endpoint serves it (`desktop/app/internal/extension/extension.mbt`).
pub async fn Connection::request(
  self : Connection,
  request : @protocol.SshRequest,
) -> @protocol.SshReply {
  guard request.host_id == self.profile.id &&
    request.epoch == self.epoch &&
    self.rpc is Some(rpc) &&
    !rpc.is_closed() else {
    return SshUnsent("SSH connection is unavailable; reconnect this host")
  }
  let value = rpc.request(method_=request.method_, params=request.params) catch {
    @jsonrpc.ResponseError::Failed(message~, ..) => return SshRefused(message)
    error => return SshUnknown("SSH disconnected before the reply: \{error}")
  }
  if self.rpc is None {
    SshUnknown("SSH connection changed before the reply")
  } else {
    SshSuccess(value)
  }
}

///|
/// Exactly one waiter consumes an answer. Even a duplicate local command
/// cannot deliver an answer to a later helper invocation. The
/// `ssh.auth.respond` endpoint serves it
/// (`desktop/app/internal/extension/extension.mbt`).
pub fn Connection::respond(
  self : Connection,
  response : @protocol.SshAuthResponse,
) -> @protocol.SshReply {
  guard !self.closed &&
    response.host_id == self.profile.id &&
    response.attempt == self.attempt &&
    response.epoch == self.epoch &&
    self.waiter is Some(waiter) &&
    waiter.request.request_id == response.request_id else {
    return SshUnsent("SSH authentication request has expired")
  }
  match (waiter.request.kind, response.answer) {
    (_, Cancel) => self.close()
    (Confirm, Accept) | (Password | Passphrase | Challenge, Value(_)) => {
      self.waiter = None
      ignore(waiter.answer.try_put(response.answer)) catch {
        _ => ()
      }
    }
    _ =>
      return SshRefused("Answer does not match the SSH authentication request")
  }
  SshSuccess({})
}

///|
/// Bootstrap owns startup; after initialize, the WebSocket owns the remote
/// server and only the TCP forwarder remains. No RPC travels over SSH
/// stdin/stdout, and requests never replay. The window host's bridge actor
/// runs one of these per connect command and forwards its events to the
/// frontend (`desktop/app/internal/extension/extension.mbt`).
pub async fn Connection::run(
  self : Connection,
  emit : (Json) -> Unit,
  model_environment? : async () -> Map[String, String],
) -> Unit {
  let mut stderr = Buffer()
  defer self.close()
  let result : Result[Unit, Error] = try {
    let settings = match model_environment {
      Some(load) => Some(model_environment_input(load()))
      None => None
    }
    guard self.askpass is Some(askpass) else {
      raise SshError("SSH authentication helper is unavailable in this host")
    }
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        self.stop.get()
        raise SshError("SSH connection cancelled")
      })
      let auth_server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      defer auth_server.close()
      let token = @uuid.mint()
      let environment : Map[String, String] = {
        "SSH_ASKPASS": askpass,
        "SSH_ASKPASS_REQUIRE": "force",
        "SEEKMOON_ASKPASS": "1",
        "SEEKMOON_ASKPASS_TOKEN": token,
        "SEEKMOON_ASKPASS_ADDRESS": auth_server.local_addr().to_string(),
        "LC_ALL": "C",
      }
      group.spawn_bg(() => self.serve_auth(auth_server, token, emit))
      let args = arguments(self.profile.command)
      args.push(remote_command(model_environment=settings is Some(_)))
      // Both SSH children write their diagnostics to this one pipe; the parent
      // keeps its end open while either may still be spawned.
      let (errors, error_output) = @process.read_from_process()
      defer errors.close()
      defer error_output.close()
      group.spawn_bg(allow_failure=true, () => {
        let chunk = FixedArray::make(4096, b'\x00')
        for ;; {
          let count = errors.read_into(chunk.mut_view())
          guard count > 0 else { break }
          if stderr.length() + count > 8192 {
            stderr = Buffer()
          }
          for index in 0..<count {
            stderr.write_byte(chunk[index])
          }
          if @utf8.decode_lossy(stderr.to_bytes()).contains(
              "Permission denied, please try again.",
            ) {
            self.rejected = true
            // Preserve diagnostics, but consume the rejection marker once.
            stderr = Buffer()
            stderr.write_bytesview(b"Authentication was rejected.\n")
          }
        }
      })
      let bootstrap = @process.spawn(
        group,
        "ssh",
        args,
        extra_env=environment,
        stdin=FeedFromParent,
        stdout=Collect,
        stderr=Shared(error_output),
        no_console_window=true,
        cancel_handler=@process.graceful_cancel(timeout=1000),
      )
      let lifetime = bootstrap.stdin
      defer lifetime.close()
      let reader = bootstrap.stdout
      defer reader.close()
      group.spawn_bg(() => {
        if settings is Some(line) {
          lifetime.text.write(line)
        }
      })
      let mut released = false
      group.spawn_bg(() => {
        let code = bootstrap.wait()
        if !released || code != 0 {
          raise SshError("SSH bootstrap exited \{code}")
        }
      })
      let (port, instance) = @async.with_timeout(
        1_200_000,
        error=SshError(
          "SSH startup timed out after 20 minutes, including authentication",
        ),
        () => {
          for ;; {
            let line = Buffer()
            for ;; {
              guard line.length() < 65536 else {
                raise SshError("SSH bootstrap output too large")
              }
              let byte = reader.read_exactly(1)
              if byte == b"\n" {
                break
              }
              line.write_bytesview(byte)
            }
            match bootstrap_record(@utf8.decode_lossy(line.to_bytes())) {
              Some(Progress(stage)) => emit({ "stage": stage })
              Some(Endpoint(port~, instance~)) => break (port, instance)
              None => continue
            }
          }
        },
      )
      let reservation = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
      let address = reservation.local_addr()
      reservation.close()
      let forward = [
        "-oExitOnForwardFailure=yes",
        "-N",
        "-L",
        "127.0.0.1:\{address.port}:127.0.0.1:\{port}",
        ..arguments(self.profile.command),
      ]
      let tunnel = @process.spawn(
        group,
        "ssh",
        forward,
        extra_env=environment,
        stdin=Empty,
        stderr=Shared(error_output),
        no_console_window=true,
        cancel_handler=@process.graceful_cancel(timeout=1000),
      )
      group.spawn_bg(() => {
        let code = tunnel.wait()
        raise SshError("SSH forwarding exited \{code}")
      })
      let ws = @async.with_timeout(
        1_200_000,
        error=SshError(
          "SSH forwarding timed out after 20 minutes, including authentication",
        ),
        () => {
          let mut remaining = 15_000
          let http = for ;; {
            if tunnel.try_wait() is Some(code) {
              raise SshError("SSH forwarding exited \{code}")
            }
            let client = @http.ClientConnection(
              "http://127.0.0.1:\{address.port}",
            ) catch {
              _ => {
                if self.waiter is None {
                  remaining -= 25
                }
                guard remaining > 0 else {
                  raise SshError(
                    "SSH forwarding did not become ready within 15 seconds outside authentication",
                  )
                }
                @async.sleep(25)
                continue
              }
            }
            break client
          }
          errdefer http.close()
          @async.with_timeout(15_000, () => {
            @websocket.Conn::from_http_client(http, "/host")
          })
        },
      )
      let rpc = @jsonrpc.Client(
        TcpTransport::{ socket: ws, },
        inbound_capacity=256,
      )
      defer rpc.close()
      group.spawn_bg(() => {
        defer ws.close()
        rpc.run()
      })
      let reply = @async.with_timeout(10_000, () => {
        rpc.request(method_="initialize", params={
          "protocol": 1,
          "instance": instance,
        })
      })
      guard reply is { "protocol": 1, "instance": String(actual), .. } &&
        actual == instance else {
        raise SshError("Remote app-server identity changed during forwarding")
      }
      // The server has claimed this socket before acknowledging initialize.
      // EOF now ends the bootstrap shell without cancelling the remote service.
      released = true
      lifetime.close()
      let bootstrap_code = @async.with_timeout(10_000, () => {
        @async.any([
          () => bootstrap.wait(),
          () => {
            rpc.wait_closed()
            raise SshError("Remote app-server closed during startup")
          },
        ])
      })
      guard bootstrap_code == 0 else {
        raise SshError("SSH bootstrap exited \{bootstrap_code}")
      }
      // Notifications arriving during `initialize` / `bootstrap.wait()` stay
      // buffered in `rpc`'s inbound queue, so read directly until `agent.connected`.
      let connected = @async.with_timeout(
        10_000,
        error=SshError("Remote app-server did not announce its host protocol"),
        () => {
          while rpc.recv() is Some(msg) {
            match msg {
              Notification(notification) =>
                if notification.method_name() == "agent.connected" {
                  return notification.params()
                }
              Request(request) =>
                rpc.respond_error(
                  request,
                  code=-32601,
                  message="Method not found",
                )
            }
          }
          raise SshError(
            "Remote app-server closed before announcing its host protocol",
          )
        },
      )
      guard !rpc.is_closed() else {
        raise SshError("Remote app-server closed during startup")
      }
      self.rpc = Some(rpc)
      emit({ "method": "agent.connected", "params": connected })
      while rpc.recv() is Some(msg) {
        match msg {
          Notification(notification) =>
            emit({
              "method": notification.method_name(),
              "params": notification.params(),
            })
          Request(request) =>
            rpc.respond_error(request, code=-32601, message="Method not found")
        }
      }
      group.return_immediately()
    })
    Ok(())
  } catch {
    error => Err(error)
  }
  self.rpc = None
  let detail = @utf8.decode_lossy(stderr.to_bytes()).trim()
  let summary = match result {
    Ok(_) => "SSH disconnected"
    Err(SshError(reason)) => "SSH connection failed: \{reason}"
    Err(error) => "SSH connection failed: \{error}"
  }
  let message = if detail.is_empty() {
    summary
  } else {
    "\{summary}\n\{detail}"
  }
  emit({ "disconnected": message })
}
