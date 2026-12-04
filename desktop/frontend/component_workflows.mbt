///|
fn Model::workflow_owner(self : Model) -> @interop.ConversationIdentity? {
  guard self.screen is Chat &&
    self.dock_state().active is Some(Workflows) &&
    self.file_panel_visible() else {
    return None
  }
  if self.cloud_selected() {
    return self.cloud_identity()
  }
  self
  .active_conversation()
  .filter(conv => conv.has_begun())
  .map(conv => {
    @interop.Host({ channel: conv.device, session: conv.session_id, })
  })
}

///|
fn Model::workflow_generating(self : Model) -> Bool {
  if self.cloud_selected() {
    self.cloud_conversation().map_or(false, conv => conv.generating)
  } else {
    self.active_conversation().map_or(false, conv => conv.is_running())
  }
}

///|
fn Model::visible_workflows(self : Model) -> Array[@workflow.Run] {
  let legacy = self.active_conversation().map_or([], conv => conv.workflows)
  guard self.workflow_owner() is Some(owner) else { return legacy }
  let history = match self.workflow_history {
    Some(Ok(runs)) => runs
    _ => []
  }
  let scripts = @workflow.with_jobs(owner.session(), history, self.jobs.jobs)
  [..legacy, ..scripts]
}

///|
/// Read full records only while inspecting workflows. The compact/paged Cloud
/// transcript intentionally omits tool metadata needed to restore a prior run.
fn reconcile_workflow_history(
  dispatch : @cmd.Emit[Msg],
  previous : Model,
  model : Model,
) -> (@cmd.Cmd, Model) {
  let owner = model.workflow_owner()
  let same = previous.workflow_owner() == owner &&
    previous.account_epoch == model.account_epoch
  if same &&
    !(owner is Some(_) &&
    previous.workflow_generating() &&
    !model.workflow_generating()) {
    return (@cmd.none, model)
  }
  let request = model.workflow_request + 1
  let model = {
    ..model,
    workflow_request: request,
    workflow_history: if same {
      model.workflow_history
    } else {
      None
    },
  }
  guard owner is Some(owner) else { return (@cmd.none, model) }
  let command = @cmd.attempt(
    result => {
      dispatch(
        WorkflowHistoryLoaded(
          request,
          result.map_err(error => {
            match error {
              @cloud_client.RequestError(failure) => failure.text(model.locale)
              _ => @interop.bridge_error_text(error)
            }
          }),
        ),
      )
    },
    () => {
      let session = owner.session()
      let document : @protocol.SessionDocument = match owner {
        Cloud(account~, ..) => {
          guard model.account is Some(credentials) &&
            credentials.user.user_id == account else {
            raise @cloud_client.RequestError(Unauthorized)
          }
          let body = @cloud_client.request(
            @cloud_client.cloud_origin,
            "/v1/sessions/\{@uri.encode_component(session)}/messages",
            Get,
            token=credentials.token,
          )
          guard body is { "session": raw, .. } else {
            raise @cloud_client.RequestError(Malformed)
          }
          @json.from_json(raw)
        }
        Host(key) => {
          let conv = model.active_conversation().unwrap()
          let reply = read_host_session(
            key.channel,
            session,
            workspace=Some(conv.project().path),
            archived=conv.is_archived_read_only(),
          )
          reply.session
        }
      }
      @workflow.from_history(session, document.events.unwrap_or([]))
    },
  )
  (command, model)
}
