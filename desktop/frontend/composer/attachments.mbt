///|
#derive(Eq)
priv enum AttachmentPhase {
  AttachmentPreparing
  AttachmentImporting
  AttachmentStaged(name~ : String)
}

///|
#derive(Eq)
priv struct AttachmentRequest {
  id : Int32
  source : @protocol.AttachmentSource
  attachment_workspace : @common.Uri?
  previewed : Bool
  phase : AttachmentPhase
}

///|
fn pick_attachments(
  input : Input,
  emit : @cmd.Emit[@image_input.Event],
) -> @cmd.Cmd {
  // Native selection exposes an exact path. The browser File API deliberately
  // hides it, so browser/remote selections must upload their actual bytes.
  let host = match input.identity.owner.host() {
    Some(host) if host.channel == @interop.Local &&
      input.attachment_workspace() is Some(_) &&
      @interop.openseek_api() is Some(_) => host
    _ => return @image_input.pick(emit)
  }
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply : @protocol.PickAttachmentReply = @interop.bridge_request(
        host.channel,
        @commands.host_pick_attachment,
        @protocol.NoPayload,
      ) catch {
        error => {
          scheduler.add(
            emit(
              @image_input.NativePicked(
                Err(@image_input.Bridge(@interop.bridge_problem(error))),
              ),
            ),
          )
          return
        }
      }
      scheduler.add(emit(@image_input.NativePicked(Ok(reply.path))))
    })
    |> ignore
  })
}

///|
fn prepare_attachment(
  identity : Identity,
  request : AttachmentRequest,
  emit : @cmd.Emit[Msg],
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      guard identity.owner.host() is Some(host) &&
        request.attachment_workspace is Some(attachment_workspace) else {
        return
      }
      let reply : @protocol.PrepareAttachmentReply = @interop.bridge_request(
        host.channel,
        @commands.fs_prepare_attachment,
        {
          session: host.session,
          workspace: attachment_workspace.path,
          source: request.source,
        },
      ) catch {
        error => {
          scheduler.add(
            emit(
              AttachmentPrepared(
                identity,
                request.attachment_workspace,
                request.id,
                Err(Bridge(@interop.bridge_problem(error))),
              ),
            ),
          )
          return
        }
      }
      let result = match reply {
        @protocol.AttachmentRefused(refusal) => Err(Refused(refusal))
        other => Ok(other)
      }
      scheduler.add(
        emit(
          AttachmentPrepared(
            identity,
            request.attachment_workspace,
            request.id,
            result,
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
// Import the exact Host draft submitted by the user. Keep successful paths on
// partial failure so retrying does not copy the same files again.
fn import_attachments(
  identity : Identity,
  host : @interop.ConversationKey,
  workspace : @common.Uri,
  requests : Array[AttachmentRequest],
  sequence : Int32,
  draft : Draft,
  choice : FollowupChoice?,
  emit : @cmd.Emit[Msg],
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let imported : Array[(Int32, String)] = []
      let mut failure : AttachmentFailure? = None
      for request in requests {
        let reply : @protocol.ImportAttachmentReply = @interop.bridge_request(
          host.channel,
          @commands.fs_import_attachment,
          {
            session: host.session,
            workspace: workspace.path,
            source: request.source,
          },
        ) catch {
          error => {
            failure = Some(Bridge(@interop.bridge_problem(error)))
            break
          }
        }
        match reply {
          ImportedAttachment(path~) => imported.push((request.id, path))
          ImportAttachmentRefused(refusal) => {
            failure = Some(Refused(refusal))
            break
          }
        }
      }
      scheduler.add(
        emit(
          AttachmentsImported(
            identity~,
            workspace~,
            sequence~,
            first=requests[0].id,
            draft~,
            choice~,
            paths=imported,
            failure~,
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
fn Entry::prepare_attachments(
  self : Entry,
  sources : Array[@protocol.AttachmentSource],
  emit : @cmd.Emit[Msg],
) -> (Entry, @cmd.Cmd) {
  if sources.is_empty() {
    return (self, @cmd.none)
  }
  guard self.attachment_workspace is Some(_) || self.owner is @interop.Cloud(..) else {
    return ({ ..self, image_error: Some(WorkspaceRequired), }, @cmd.none)
  }
  let requests = self.attachment_requests.copy()
  let commands : Array[@cmd.Cmd] = []
  let mut sequence = self.attachment_sequence
  for source in sources {
    sequence += 1
    let request = AttachmentRequest::{
      id: sequence,
      previewed: false,
      source,
      attachment_workspace: self.attachment_workspace,
      phase: match source {
        AttachmentBytes(name~, ..) => AttachmentStaged(name~)
        AttachmentPath(_) => AttachmentPreparing
      },
    }
    requests.push(request)
    if request.phase is AttachmentPreparing {
      commands.push(prepare_attachment(self.identity(), request, emit))
    }
  }
  (
    { ..self, attachment_requests: requests, attachment_sequence: sequence, },
    @cmd.batch(commands),
  )
}

///|
fn Entry::without_attachment(self : Entry, id : Int32) -> Entry {
  {
    ..self,
    attachment_requests: self.attachment_requests.filter(request => {
      request.id != id
    }),
  }
}

///|
fn Entry::attachment_failed(
  self : Entry,
  id : Int32,
  message : AttachmentFailure,
) -> Entry {
  { ..self.without_attachment(id), image_error: Some(message), }
}

///|
fn Entry::with_attachment_phase(
  self : Entry,
  id : Int32,
  phase : AttachmentPhase,
) -> Entry {
  {
    ..self,
    attachment_requests: self.attachment_requests.map(request => {
      if request.id == id {
        { ..request, phase, }
      } else {
        request
      }
    }),
  }
}

///|
fn Entry::attachment_reference(self : Entry, path : String) -> Entry {
  {
    ..self,
    draft: self.draft.with_mention({
      ref_: @mention_context.File(path~),
      range: None,
    }),
  }
}

///|
fn AttachmentRequest::preview(
  self : AttachmentRequest,
  identity : Identity,
  emit : @cmd.Emit[Action],
  close~ : Bool = false,
) -> @cmd.Cmd {
  if close && !self.previewed {
    return @cmd.none
  }
  let name = attachment_name(self.source)
  let path = @common.Uri::from(
    scheme="openseek-draft",
    path=preview_path(self.id, name),
  ) catch {
    _ => return @cmd.none
  }
  emit(
    PreviewAttachment(
      identity~,
      path~,
      source=if close { None } else { Some(self.source) },
    ),
  )
}

///|
fn preview_path(id : Int32, name : String) -> String {
  "/.openseek/drafts/\{id}/\{name}"
}

///|
/// Resolve only the source of a quotation, never its selected text or comment.
fn Draft::replace_preview(self : Draft, from : String, to : String?) -> Draft {
  let mentions = self.mentions.filter_map(mention => {
    guard mention.ref_ is OfficeSelection(materialized~) &&
      @mention_context.office_selection_summary(materialized) is Some(summary) &&
      summary.file == from else {
      return Some(mention)
    }
    guard to is Some(file) else { return None }
    let value = @json.parse(materialized) catch { _ => return None }
    guard value is { "source": Object(source), .. } else { return None }
    if source.get("file") is Some(String(_)) {
      source["file"] = Json(file)
    }
    if source.get("reference") is Some(Object(reference)) &&
      reference.get("file") is Some(String(_)) {
      reference["file"] = Json(file)
    }
    Some({ ..mention, ref_: OfficeSelection(materialized=value.stringify()), })
  })
  { ..self, mentions, }
}

///|
/// Cloud receives sources in submission order. Use that position for the
/// temporary reference so removing an earlier chip cannot retarget a quote.
fn Draft::cloud_previews(
  self : Draft,
  requests : Array[AttachmentRequest],
) -> Draft {
  let mut draft = self
  for index, request in requests {
    if request.id != index + 1 {
      let name = attachment_name(request.source)
      draft = draft.replace_preview(
        preview_path(request.id, name),
        Some(preview_path(index + 1, name)),
      )
    }
  }
  draft
}

///|
pub fn Draft::with_imported_attachment(
  self : Draft,
  id : Int32,
  source : @protocol.AttachmentSource,
  path : String,
  root? : @common.Uri,
) -> Draft {
  let file = root.map_or(path, dir => {
    dir.path.trim_end(chars="/").to_owned() + "/" + path
  })
  self
  .replace_preview(preview_path(id, attachment_name(source)), Some(file))
  .with_mention({ ref_: File(path~), range: None, })
}

///|
fn attachment_name(source : @protocol.AttachmentSource) -> String {
  match source {
    AttachmentBytes(name~, ..) => name
    AttachmentPath(path) =>
      path.rev_split_once("/").map_or(path, pair => pair.1.to_owned())
  }
}

///|
/// Reuse file mentions while ensuring an uploaded original is present in a
/// task's newly created worktree. No extraction or sidecar file is involved.
pub async fn stage_attachments(
  channel : @interop.ChannelId,
  session : String,
  workspace : String,
  source_root : String,
  mentions : Array[@mention_context.MentionRef],
) -> Unit {
  let paths : Array[String] = []
  for mention in mentions {
    if mention is @mention_context.File(path~) &&
      path.has_prefix(".openseek/attachments/") &&
      !paths.contains(path) {
      paths.push(path)
    }
  }
  if paths.is_empty() {
    return
  }
  ignore(
    @interop.bridge_request(channel, @commands.fs_stage_attachments, {
      session,
      workspace,
      source_root,
      paths,
    }),
  )
}
