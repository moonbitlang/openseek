///|
const CloudSubagentsDialog = "cloud-subagent-transcripts"

///|
#derive(Eq)
priv struct CloudSubagents {
  owner : @interop.ConversationIdentity
  epoch : Int32
  child : String
  content : Result[Array[@transcript.TranscriptItem], @cloud_client.Failure]?
  preview : Int32?
}

///|
async fn read_cloud_subagent(
  token : String,
  session : String,
  child : String,
) -> Array[@transcript.TranscriptItem] {
  let path = "/v1/sessions/\{@uri.encode_component(session)}/subagents"
  let body = @cloud_client.request(
    @cloud_client.cloud_origin,
    "\{path}/\{@uri.encode_component(child)}",
    Get,
    token~,
  )
  guard body is { "records": Array([header, .. events]), .. } &&
    header is { "id": String(record_id), .. } &&
    record_id == child else {
    raise @cloud_client.RequestError(Malformed)
  }
  let items = []
  for record in events {
    let event : @protocol.SessionEvent = @json.from_json(record)
    ignore(
      @transcript.apply_session_item(
        items,
        event.item,
        ts?=event.ts,
        sequence=event.sequence,
      ),
    )
  }
  items
}

///|
fn open_cloud_subagent(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  child : String,
) -> (@cmd.Cmd, Model) {
  guard model.cloud_identity() is Some(Cloud(account~, session~) as owner) &&
    model.account is Some(credentials) &&
    credentials.user.user_id == account &&
    model.cloud.user_id == Some(account) &&
    @transcript.subrun_parent(child) == Some(session) else {
    return (@cmd.none, model)
  }
  let generation = model.cloud_subagents_generation + 1
  let read = @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : Result[
        Array[@transcript.TranscriptItem],
        @cloud_client.Failure,
      ] = Ok(read_cloud_subagent(credentials.token, session, child)) catch {
        @cloud_client.RequestError(failure) => Err(failure)
        _ => Err(@cloud_client.Malformed)
      }
      scheduler.add(dispatch(CloudSubagentsLoaded(generation, result)))
    })
    |> ignore
  })
  (
    @cmd.batch([
      if model.cloud_subagents is None {
        @dialog.show(CloudSubagentsDialog)
      } else {
        @cmd.none
      },
      read,
    ]),
    {
      ..model,
      cloud_subagents_generation: generation,
      cloud_subagents: Some({
        owner,
        epoch: model.cloud.epoch,
        child,
        content: None,
        preview: None,
      }),
    },
  )
}

///|
fn cloud_subagents_dialog(
  dispatch : @cmd.Emit[Msg],
  locale : @i18n.Locale,
  page : CloudSubagents?,
) -> @html.Html {
  let title = shell_text(locale, SubagentTranscripts)
  let children : Array[@html.Html] = []
  if page is Some(page) {
    let heading = title +
      " · " +
      @transcript.subrun_label(page.child).unwrap_or(page.child)
    children.push(
      @rui.dialog_header(@rui.dialog_title(id="cloud-subagents-title", heading)),
    )
    let body : Array[@html.Html] = []
    match page.content {
      None => body.push(@html.p(shell_text(locale, LoadingConversation)))
      Some(Err(error)) => {
        body.push(@html.p(error.text(locale)))
        body.push(
          @html.button(
            class="button secondary",
            on_click=dispatch(OpenCloudTranscriptChild(page.owner, page.child)),
            shell_text(locale, RetryLabel),
          ),
        )
      }
      Some(Ok(items)) =>
        if items.is_empty() {
          body.push(@html.p(shell_text(locale, EmptySubagentTranscript)))
        } else {
          body.push(
            @transcript_component.saved_items_view(
              locale,
              items,
              path => dispatch(CloudSubagentLink(path)),
              preview=page.preview,
              toggle=index => dispatch(CloudSubagentMarkdown(index)),
            ),
          )
        }
    }
    children.push(@html.div(class="dialog-scroll-body dialog-content", body))
  }
  @rui.dialog(
    id=CloudSubagentsDialog,
    class="dialog-size-large dialog-surface dialog-scroll-layout",
    close_label=shell_text(locale, DismissLabel),
    on_close=_ => dispatch(CloseCloudSubagents),
    on_cancel=dispatch(CloseCloudSubagents),
    attrs=@html.Attrs::build().aria_labelledby("cloud-subagents-title"),
    children,
  )
}
