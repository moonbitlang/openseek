///|
/// Keep completed imports only while an unacknowledged submission can retry.
#derive(Eq)
pub struct UploadedAttachment {
  source : @protocol.AttachmentSource
  path : String
}

///|
fn Conversation::prompt_content(
  self : Conversation,
  draft : @composer.Draft,
) -> @wire.Content raise RequestError {
  // Editing a queued message must preserve its already attached source changes.
  let edits = if self.queue_edit is Some(id) &&
    self.control is Some(control) &&
    control.queue.iter().find_first(item => item.id == id) is Some(item) {
    let (prior, _) = @mention_context.split_pdf_manual_edits(
      item.content.text(),
    )
    @mention_context.compose_pdf_manual_edits(prior, self.pdf_manual_edits)
  } else {
    self.pdf_manual_edits
  }
  prompt_content(draft, pdf_edits=edits)
}

///|
fn prompt_content(
  draft : @composer.Draft,
  pdf_edits~ : Array[@mention_context.PdfManualEdit] = [],
) -> @wire.Content raise RequestError {
  let parts : Array[@wire.ContentPart] = [
    Text(@mention_context.prepend_pdf_manual_edits(pdf_edits, draft.prompt())),
  ]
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
/// Persist the original image bytes before sending the immutable model input.
/// A failed send can reuse imports whose replies reached this client.
async fn prepare_submission(
  token : String,
  session : String,
  draft : @composer.Draft,
  attachments : Array[@protocol.AttachmentSource],
  cached : Array[UploadedAttachment],
  stored : (@protocol.AttachmentSource, String) -> Unit,
) -> @composer.Draft {
  let cached = cached.copy()
  let mut draft = draft
  for index, source in attachments {
    let prepared = @cloud_client.prepare_attachment(token, session, source)
    let path = match prepared {
      @protocol.WorkspaceAttachment(path~) => path
      @protocol.AttachmentRefused(_) =>
        raise @cloud_client.RequestError(Malformed)
      @protocol.AttachmentUploadRequired(..) | @protocol.AttachmentImage(..) =>
        match cached.iter().find_first(upload => upload.source == source) {
          Some(upload) => upload.path
          None => {
            guard @cloud_client.import_attachment(token, session, source)
              is @protocol.ImportedAttachment(path~) else {
              raise @cloud_client.RequestError(Malformed)
            }
            cached.push({ source, path, })
            stored(source, path)
            path
          }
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
    if cached.any(upload => upload.source == source) {
      continue
    }
    guard @cloud_client.import_attachment(token, session, source)
      is @protocol.ImportedAttachment(path~) else {
      raise @cloud_client.RequestError(Malformed)
    }
    cached.push({ source, path, })
    stored(source, path)
  }
  // Reuse the same inline limits and immutable artifact envelope as Local.
  // Materialization belongs to this submitted snapshot, not the live selection.
  let mentions : Array[@composer.Mention] = []
  for mention in draft.mentions {
    if mention.ref_ is @mention_context.SemanticSearch(reference) &&
      !reference.is_inlineable() {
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
