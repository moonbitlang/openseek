///|
test "excerpt cache supports both text and binary payloads, deduplicates reads, and fences owners and ABA" {
  let access : @cloud_client.Access = { token: "ts_excerpt_secret", epoch: 1, }
  let live = {
    ..base_input(),
    focused: None,
    cloud_account: Some("user-1"),
    cloud_access: Some(access),
    active_session: "session-excerpt-1",
    archived: false,
  }
  let owner = live.artifact_owner()
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let docx_ref = "artifact/proposal-v1.docx"
  let md_ref = "docs/spec.md"

  // BinaryContent settles to ReadyExcerpt(BinaryPayload) instead of PreviewUnavailable!
  let (loading_m, _) = pinned_model(live).update(
    live,
    ExcerptRequested(docx_ref),
    emit,
  )
  assert_true(
    loading_m.excerpt_files.0.get(docx_ref) is Some(LoadingExcerpt(1)),
  )
  // Duplicate request for same file while loading is deduplicated.
  let (dup_m, _) = loading_m.update(live, ExcerptRequested(docx_ref), emit)
  assert_eq(dup_m.next_excerpt_request_id, 2)

  let (ready_bin, _) = dup_m.update(
    live,
    ExcerptResolved(
      owner,
      1,
      docx_ref,
      ArtifactReply(
        @protocol.BinaryContent(
          data_base64="UEsDBAo=",
          media_type="application/vnd.openxmlformats-officedocument.wordprocessingml.document",
          sig="etag-docx",
        ),
      ),
    ),
    emit,
  )
  assert_true(
    ready_bin.excerpt_files.0.get(docx_ref)
    is Some(
      ReadyExcerpt(
        @file_excerpt.BinaryPayload(
          data_base64="UEsDBAo=",
          media_type="application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        ),
      ),
    ),
  )

  // Text payload settles to ReadyExcerpt(TextPayload).
  let (loading_md, _) = ready_bin.update(live, ExcerptRequested(md_ref), emit)
  let (ready_md, _) = loading_md.update(
    live,
    ExcerptResolved(
      owner,
      2,
      md_ref,
      ArtifactReply(
        @protocol.Content(
          content="# Spec\n\nBody text.",
          absolute="/workspace/docs/spec.md",
          sig="etag-md",
        ),
      ),
    ),
    emit,
  )
  assert_true(
    ready_md.excerpt_files.0.get(md_ref)
    is Some(ReadyExcerpt(@file_excerpt.TextPayload("# Spec\n\nBody text."))),
  )

  // Retryable HTTP 503 recovers via ExcerptRetryRequested; 401 notifies cloud_unauthorized.
  let retry_ref = "artifact/sales-v1.xlsx"
  let (m1, _) = pinned_model(live).update(
    live,
    ExcerptRequested(retry_ref),
    emit,
  )
  let (m503, _) = m1.update(
    live,
    ExcerptResolved(owner, 1, retry_ref, ArtifactCloudError(Http(503), access)),
    emit,
  )
  assert_true(
    m503.excerpt_files.0.get(retry_ref)
    is Some(FailedExcerpt(CloudError(Http(503)))),
  )
  let (m_retry, _) = m503.update(live, ExcerptRetryRequested(retry_ref), emit)
  assert_true(m_retry.excerpt_files.0.get(retry_ref) is Some(LoadingExcerpt(2)))

  let expired : Array[@cloud_client.Access] = []
  let (m401, _) = m_retry.update(
    live,
    ExcerptResolved(
      owner,
      2,
      retry_ref,
      ArtifactCloudError(Unauthorized, access),
    ),
    emit,
    cloud_unauthorized=@cmd.Emit(a => {
      expired.push(a)
      @cmd.none
    }),
  )
  assert_true(expired == [access])
  assert_true(
    m401.excerpt_files.0.get(retry_ref)
    is Some(FailedExcerpt(CloudError(Unauthorized))),
  )

  // Owner transition (archive) clears excerpt cache and rejects stale replies.
  let archived = { ..live, archived: true, }
  let (after_archive, _) = m1.update(
    archived,
    ExcerptResolved(
      owner,
      1,
      retry_ref,
      ArtifactReply(@protocol.Content(content="stale", absolute="/a", sig="s")),
    ),
    emit,
  )
  assert_true(after_archive.excerpt_files.0.is_empty())
}
