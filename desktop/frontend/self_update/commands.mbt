///|
/// Ask the host to check the release manifest. Every outcome lands in
/// `CheckFinished`: op failures (bridge missing, host error) fold into
/// `Unreachable`, so the handler has one shape to route.
pub fn check_for_updates(
  dispatch : @cmd.Emit[Msg],
  explicit~ : Bool,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : @protocol.CheckUpdateReply = @interop.bridge_request(
        Local,
        @commands.update_check,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        error => Unreachable(reason=@interop.bridge_error_text(error))
      }
      scheduler.add(dispatch(CheckFinished(result~, explicit~)))
    })
    |> ignore
  })
}

///|
/// Ask the host-owned update actor to download and verify the release
/// package. A successful reply only means the work was accepted;
/// `update.downloaded` triggers `Downloaded` after staging, and
/// `update.download_failed` carries a background failure.
fn download_update(dispatch : @cmd.Emit[Msg]) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      ignore(
        @interop.bridge_request(
          Local,
          @commands.update_download,
          @protocol.EmptyPayload::NoPayload,
        ) catch {
          error => {
            scheduler.add(
              dispatch(Failed(message=@interop.bridge_error_text(error))),
            )
            return
          }
        },
      )
    })
    |> ignore
  })
}

///|
/// Request the platform-specific restart action from the page's own host.
fn apply_update(dispatch : @cmd.Emit[Msg]) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        Local,
        @commands.update_apply,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        error => {
          scheduler.add(
            dispatch(Failed(message=@interop.bridge_error_text(error))),
          )
          return
        }
      }
      scheduler.add(dispatch(RestartReply(reply)))
    })
    |> ignore
  })
}
