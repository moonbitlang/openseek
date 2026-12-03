///|
/// Read immutable installed-package metadata from the desktop host. This is a
/// separate operation from settings because changing a preference must never
/// change the version shown by the application.
fn Model::fetch_app_info(self : Model, dispatch : @cmd.Emit[Msg]) -> @cmd.Cmd {
  guard self.is_desktop else { return @cmd.none }
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        Local,
        @commands.app_info,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        _ => return
      }
      scheduler.add(
        dispatch(
          AppInfoLoaded(version=reply.version, console_url=reply.console_url),
        ),
      )
    })
    |> ignore
  })
}

///|
/// Whether restarting now would cut a conversation off mid-run.
fn Model::any_conversation_busy(self : Model) -> Bool {
  self.conversations.any(conv => {
    conv.is_running() || !(conv.controls.compaction is NotCompacting)
  })
}

///|
/// Delegate a self-update message to the `self_update` subpackage and execute
/// any root-shell effect it requests.
fn apply_self_update(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  msg : @self_update.Msg,
) -> (@cmd.Cmd, Model) {
  let (cmd, self_update, effect) = model.self_update.update(
    dispatch.map(m => SelfUpdate(m)),
    msg,
    locale=model.locale,
    any_conversation_busy=msg is ActionClicked && model.any_conversation_busy(),
  )
  let next = { ..model, self_update, }
  match effect {
    None => (cmd, next)
    Some(NotifyError(message)) => {
      let (notify_cmd, notified) = next.notify_error(dispatch, message)
      (@cmd.batch([cmd, notify_cmd]), notified)
    }
    Some(OpenExternalLink(url)) =>
      (@cmd.batch([cmd, open_external_link(dispatch, url)]), next)
    Some(CloseWindow) => (@cmd.batch([cmd, close_window()]), next)
  }
}
