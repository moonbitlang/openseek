// Parameterized PTY RPC operations as methods on `Connection`, fenced by
// physical transport identity and coordinated with `Router`'s opening
// lifecycle. No dependency on terminal UI messages or localization.

///|
fn classify_open_failure(error : Error) -> OpenFailure {
  match error {
    CloudTerminalUnavailable(reason) => CloudUnavailable(reason)
    _ => {
      let text = @interop.bridge_error_text(error)
      match @interop.bridge_failure(error) {
        Refused => Refused(text)
        Unsent => Unsent(text)
        Unknown => Unknown(text)
      }
    }
  }
}

///|
/// Open a PTY session on `self`, registering `opening_id` with `router` before
/// any async handshake so closing the tab while Cloud authentication is in
/// flight aborts before `terminal.open` is ever sent.
pub fn Connection::open_session(
  self : Connection,
  opening_id~ : String,
  session~ : String,
  workspace~ : @common.Uri?,
  cols~ : Int32,
  rows~ : Int32,
  command? : String,
  on_cloud_event~ : (CloudEvent) -> @cmd.Cmd,
  on_opened~ : (Connection, TransportId?, String) -> @cmd.Cmd,
  on_failed~ : (OpenFailure) -> @cmd.Cmd,
) -> @cmd.Cmd {
  match workspace {
    Some(resource) if self is Host(host) &&
      !@resource.belongs_to(resource, host) =>
      return on_failed(Unsent("Workspace does not belong to host channel"))
    _ => ()
  }
  @cmd.custom_cmd(scheduler => {
    // Register before awaiting Cloud authentication so cancellation while
    // authenticating prevents `terminal.open` from ever being sent.
    router.begin_opening(opening_id~, connection=self)
    @js.Promise::from_async(() => {
      let transport : TransportId? = try {
        match self {
          Cloud(..) => {
            let (_, tid) = connect_cloud(on_cloud_event, scheduler, self)
            Some(tid)
          }
          Host(channel) => {
            let tid = @interop.current_host_transport(channel).map(t => {
              TransportId::Host(t)
            })
            if tid is Some(t) {
              ignore(router.register_transport(self, t))
            }
            tid
          }
        }
      } catch {
        error => {
          router.reject_opening(opening_id~)
          scheduler.add(on_failed(classify_open_failure(error)))
          return
        }
      }
      // Verify the opening is still active after awaiting Cloud auth, and bind
      // its physical transport exactly once before sending `terminal.open`.
      guard router.mark_opening_sending(opening_id~, transport?) else { return }
      let reply = terminal_request(self, transport, @commands.terminal_open, {
        session,
        workspace: workspace.map(value => value.path),
        cols,
        rows,
        command,
      }) catch {
        error => {
          router.reject_opening(opening_id~)
          scheduler.add(on_failed(classify_open_failure(error)))
          return
        }
      }
      // If the tab was cancelled while `terminal.open` was in flight, retire
      // the orphaned PTY on the exact original transport immediately.
      if router.reap_cancelled_opening(
          opening_id~,
          pty_id=reply.id,
          resolved_transport?=transport,
        ) {
        return
      }
      scheduler.add(on_opened(self, transport, reply.id))
    })
    |> ignore
  })
}

///|
async fn Connection::write_input(
  self : Connection,
  transport? : TransportId,
  id~ : String,
  chunk~ : InputChunk,
) -> Unit raise InputWriteFailure {
  ignore(
    terminal_request(self, transport, @commands.terminal_input, {
      id,
      data: if chunk.binary {
        None
      } else {
        Some(chunk.data)
      },
      data_base64: if chunk.binary {
        Some(chunk.data)
      } else {
        None
      },
    }),
  ) catch {
    error =>
      if connection_lost(self, transport, error) {
        raise ConnectionLost
      } else {
        raise WriteFailed(@interop.bridge_error_text(error))
      }
  }
}

///|
pub fn Connection::send_input(
  self : Connection,
  transport? : TransportId,
  id~ : String,
  batch~ : InputBatch,
  on_settled~ : (InputWriteFailure?) -> @cmd.Cmd,
) -> @cmd.Cmd {
  @cmd.attempt(
    result => {
      on_settled(
        match result {
          Ok(_) => None
          Err(failure) => Some(failure)
        },
      )
    },
    () => self.write_input(transport?, id~, chunk=batch.chunk),
  )
}

///|
pub fn Connection::send_resize(
  self : Connection,
  transport? : TransportId,
  id~ : String,
  cols~ : Int32,
  rows~ : Int32,
) -> @cmd.Cmd {
  @cmd.effect(() => {
    ignore(
      terminal_request(self, transport, @commands.terminal_resize, {
        id,
        cols,
        rows,
      }) catch {
        _ => return
      },
    )
  })
}

///|
/// Fire one input batch asynchronously and hand its settlement + scheduler
/// callback back to the router.
fn fire_input_request(
  connection : Connection,
  transport : TransportId?,
  id : String,
  batch : InputBatch,
  on_settled : (InputWriteFailure?, (@cmd.Cmd) -> Unit) -> Unit,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let failure = try {
        connection.write_input(transport?, id~, chunk=batch.chunk)
        None
      } catch {
        err => Some(err)
      }
      on_settled(failure, cmd => scheduler.add(cmd))
    })
    |> ignore
  })
}

///|
/// Fire one cumulative output acknowledgement asynchronously, pinned to
/// `transport` when known so a delayed ack after socket replacement cannot
/// land on a fresh connection.
fn fire_ack_request(
  connection : Connection,
  transport : TransportId?,
  id : String,
  sequence : Int32,
) -> Unit {
  @js.Promise::from_async(() => {
    ignore(
      terminal_request(connection, transport, @commands.terminal_ack, {
        id,
        sequence,
      }) catch {
        _ => return
      },
    )
  })
  |> ignore
}

///|
fn fire_close_request(
  connection : Connection,
  transport : TransportId?,
  id : String,
) -> Unit {
  @js.Promise::from_async(() => {
    ignore(
      terminal_request(connection, transport, @commands.terminal_close, { id, }) catch {
        _ => return
      },
    )
  })
  |> ignore
}

///|
pub fn Connection::send_close(
  self : Connection,
  transport? : TransportId,
  id~ : String,
) -> @cmd.Cmd {
  @cmd.custom_cmd(_ => fire_close_request(self, transport, id))
}
