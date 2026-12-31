///|
fn prompt_content(draft : @composer.Draft) -> @wire.Content raise RequestError {
  let parts : Array[@wire.ContentPart] = [Text(draft.prompt())]
  for image in draft.images {
    parts.push(
      Image(
        @wire.Image::from_data_url(image.url) catch {
          _ => raise @cloud_client.RequestError(InvalidImage)
        },
      ),
    )
  }
  Content(parts)
}

///|
#derive(Eq)
enum InputPhase {
  Preparing(@composer.Draft, Array[@protocol.AttachmentSource])
  Prepared(@wire.Content)
  Dispatched
}

///|
fn InputPhase::new(
  draft : @composer.Draft,
  attachments : Array[@protocol.AttachmentSource],
) -> InputPhase {
  if attachments.is_empty() &&
    draft.images.is_empty() &&
    !draft.mentions.any(m => {
      m.ref_ is @mention_context.SemanticSearch(r) && !r.is_inlineable()
    }) {
    Dispatched
  } else {
    Preparing(draft, attachments)
  }
}

///|
/// The subscription lives exactly as long as the unsent input. Dropping the
/// input stops the next request even if an earlier upload finishes late.
fn upload(
  epoch : Int32,
  session : String,
  target : SubmissionTarget,
  draft : @composer.Draft,
  attachments : Array[@protocol.AttachmentSource],
  token : String,
  emit : @cmd.Emit[Msg],
) -> @sub.Sub {
  let key = match target {
    Turn(n) => "turn-\{n}"
    Followup(_, id) => id
  }
  @sub.custom_sub(
    "cloud-files-\{epoch}:\{session}:\{key}",
    Local,
    Observation,
    (_, scheduler) => {
      let mut active = true
      @js.Promise::from_async(() => {
        let result = try {
          let prepared = prepare_submission(
            token,
            session,
            draft,
            attachments,
            () => {
              if !active {
                raise @cloud_client.RequestError(WorktreeUnavailable)
              }
            },
          )
          Ok(prompt_content(prepared))
        } catch {
          @cloud_client.RequestError(error) => Err(error)
          _ => Err(Unreachable)
        }
        if active {
          scheduler.add(emit(InputPrepared(epoch, session, target, result)))
        }
      })
      |> ignore
      Some({ unload: _ => active = false, update_tagger: _ => (), })
    },
  )
}

///|
async fn prepare_submission(
  token : String,
  session : String,
  draft : @composer.Draft,
  attachments : Array[@protocol.AttachmentSource],
  check : () -> Unit raise RequestError,
) -> @composer.Draft {
  let mut draft = draft
  for index, source in attachments {
    check()
    let path = match @cloud_client.prepare_attachment(token, session, source) {
      @protocol.WorkspaceAttachment(path~) => path
      @protocol.AttachmentRefused(_) =>
        raise @cloud_client.RequestError(Malformed)
      @protocol.AttachmentUploadRequired(..) | @protocol.AttachmentImage(..) => {
        check()
        guard @cloud_client.import_attachment(token, session, source)
          is @protocol.ImportedAttachment(path~) else {
          raise @cloud_client.RequestError(Malformed)
        }
        path
      }
    }
    draft = draft.with_imported_attachment(index + 1, source, path)
  }
  for image in draft.images {
    let image_data = @wire.Image::from_data_url(image.url) catch {
      _ => raise @cloud_client.RequestError(InvalidImage)
    }
    let source = @protocol.AttachmentBytes(
      name=image.name,
      data_base64=@base64.encode(image_data.bytes),
    )
    check()
    guard @cloud_client.import_attachment(token, session, source)
      is @protocol.ImportedAttachment(..) else {
      raise @cloud_client.RequestError(Malformed)
    }
  }
  // Reuse the same inline limits and immutable artifact envelope as Local.
  // Materialization belongs to this submitted snapshot, not the live selection.
  let mentions : Array[@composer.Mention] = []
  for mention in draft.mentions {
    if mention.ref_ is @mention_context.SemanticSearch(reference) &&
      !reference.is_inlineable() {
      check()
      let reply = @cloud_client.materialize_semantic_selection(
        token,
        session,
        reference.materialize_payload(root=reference.root),
      )
      mentions.push({
        ..mention,
        ref_: @mention_context.SemanticSearchArtifact({
          path: reply.path,
          pattern_count: reference.patterns.length(),
          match_count: reply.match_count,
        }),
      })
    } else {
      mentions.push(mention)
    }
  }
  { ..draft, mentions, }
}
