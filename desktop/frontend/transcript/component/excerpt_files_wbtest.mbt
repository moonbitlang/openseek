///|
test "excerpt store deduplicates reads across cards, handles retry/401, and fences owners" {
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
  let spec1 = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: docs/spec.md\nstart: L1-L2",
    closed=true,
  ).unwrap()
  let spec2 = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: docs/spec.md\nstart: L3",
    closed=true,
  ).unwrap()
  let retry_spec = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: artifact/sales-v1.xlsx\nstart: A1:B2",
    closed=true,
  ).unwrap()
  let specs : Map[String, @workspace_file_ref.FileExcerptRef] = Map([
    (spec1.cache_key(), spec1),
    (spec2.cache_key(), spec2),
    (retry_spec.cache_key(), retry_spec),
  ])

  // Two visible excerpts pointing at the SAME file trigger only ONE read.
  let (m1, _) = pinned_model(live).update(
    live,
    ExcerptVisible(spec1.cache_key()),
    emit,
    excerpt_specs=specs,
  )
  let (m2, _) = m1.update(
    live,
    ExcerptVisible(spec2.cache_key()),
    emit,
    excerpt_specs=specs,
  )
  assert_eq(m2.next_excerpt_request_id, 2)
  assert_true(
    m2.excerpt_store.files.get("docs/spec.md") is Some(LoadingExcerpt(1)),
  )

  // Resolving the single file extracts BOTH visible cards into `views`.
  let (ready, _) = m2.update(
    live,
    ExcerptResolved(
      owner,
      1,
      "docs/spec.md",
      ArtifactReply(
        @protocol.Content(
          content="# Spec\n\nBody line 1.\n\nBody line 2.",
          absolute="/workspace/docs/spec.md",
          sig="etag-md",
        ),
      ),
    ),
    emit,
    excerpt_specs=specs,
  )
  assert_true(
    ready.excerpt_store.views.get(spec1.cache_key()) is Some(ExcerptReady(_)),
  )
  assert_true(
    ready.excerpt_store.views.get(spec2.cache_key()) is Some(ExcerptReady(_)),
  )

  // Retryable HTTP 503 recovers via ExcerptRetryRequested; 401 notifies cloud_unauthorized.
  let (r1, _) = pinned_model(live).update(
    live,
    ExcerptVisible(retry_spec.cache_key()),
    emit,
    excerpt_specs=specs,
  )
  let (r503, _) = r1.update(
    live,
    ExcerptResolved(
      owner,
      1,
      "artifact/sales-v1.xlsx",
      ArtifactCloudError(Http(503), access),
    ),
    emit,
    excerpt_specs=specs,
  )
  assert_true(
    r503.excerpt_store.files.get("artifact/sales-v1.xlsx")
    is Some(FailedExcerpt(CloudError(Http(503)))),
  )
  let (r_retry, _) = r503.update(
    live,
    ExcerptRetryRequested("artifact/sales-v1.xlsx"),
    emit,
    excerpt_specs=specs,
  )
  assert_true(
    r_retry.excerpt_store.files.get("artifact/sales-v1.xlsx")
    is Some(LoadingExcerpt(2)),
  )
  let expired : Array[@cloud_client.Access] = []
  let (r401, _) = r_retry.update(
    live,
    ExcerptResolved(
      owner,
      2,
      "artifact/sales-v1.xlsx",
      ArtifactCloudError(Unauthorized, access),
    ),
    emit,
    cloud_unauthorized=@cmd.Emit(a => {
      expired.push(a)
      @cmd.none
    }),
    excerpt_specs=specs,
  )
  assert_true(expired == [access])
  assert_true(
    r401.excerpt_store.files.get("artifact/sales-v1.xlsx")
    is Some(FailedExcerpt(CloudError(Unauthorized))),
  )

  // Owner transition (archive) clears excerpt store and ignores stale replies.
  let archived = { ..live, archived: true, }
  let (after_archive, _) = r1.update(
    archived,
    ExcerptResolved(
      owner,
      1,
      "artifact/sales-v1.xlsx",
      ArtifactReply(@protocol.Content(content="stale", absolute="/a", sig="s")),
    ),
    emit,
    excerpt_specs=specs,
  )
  assert_true(after_archive.excerpt_store.files.is_empty())
  assert_true(after_archive.excerpt_store.views.is_empty())
}
