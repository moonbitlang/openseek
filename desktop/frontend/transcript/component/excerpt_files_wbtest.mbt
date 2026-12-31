///|
test "excerpt store deduplicates reads across cards, handles retry/401, oversized, and fences owners & async ids" {
  let access : @cloud_client.Access = { token: "ts_excerpt_secret", epoch: 1, }
  let live = {
    ..base_input(),
    focused: None,
    cloud_account: Some("user-1"),
    cloud_access: Some(access),
    cloud_workspace: Some(0),
    active_session: "session-excerpt-1",
    archived: false,
  }
  let owner = live.artifact_owner()
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let spec1 = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: docs/spec.md\nstart: L1-L3",
    closed=true,
  ).unwrap()
  let spec2 = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: docs/spec.md\nstart: L5",
    closed=true,
  ).unwrap()
  let spec3 = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: docs/spec.md\nstart: L1",
    closed=true,
  ).unwrap()
  let retry_spec = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: artifact/sales-v1.xlsx\nstart: A1:B2",
    closed=true,
  ).unwrap()
  let pdf_spec = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: docs/report.pdf\nstart: page[1]",
    closed=true,
  ).unwrap()
  let specs : Map[String, @workspace_file_ref.FileExcerptRef] = Map([
    (spec1.cache_key(), spec1),
    (spec2.cache_key(), spec2),
    (spec3.cache_key(), spec3),
    (retry_spec.cache_key(), retry_spec),
    (pdf_spec.cache_key(), pdf_spec),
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

  // A third excerpt on the ALREADY-READY file extracts immediately without re-fetching.
  let (ready3, _) = ready.update(
    live,
    ExcerptVisible(spec3.cache_key()),
    emit,
    excerpt_specs=specs,
  )
  assert_eq(ready3.next_excerpt_request_id, ready.next_excerpt_request_id)
  assert_true(
    ready3.excerpt_store.views.get(spec3.cache_key()) is Some(ExcerptReady(_)),
  )

  // Retryable HTTP 503 recovers via ExcerptRetryRequested; 401 notifies cloud_unauthorized;
  // non-retryable 404 ignores ExcerptRetryRequested.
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
  // Non-retryable Unauthorized ignores retry clicks.
  let (r401_again, _) = r401.update(
    live,
    ExcerptRetryRequested("artifact/sales-v1.xlsx"),
    emit,
    excerpt_specs=specs,
  )
  assert_true(
    r401_again.excerpt_store.files.get("artifact/sales-v1.xlsx")
    is Some(FailedExcerpt(CloudError(Unauthorized))),
  )

  // Oversized reply marks FailedExcerpt(Oversized).
  let (over, _) = r1.update(
    live,
    ExcerptResolved(
      owner,
      1,
      "artifact/sales-v1.xlsx",
      ArtifactReply(@protocol.Oversized),
    ),
    emit,
    excerpt_specs=specs,
  )
  assert_true(
    over.excerpt_store.files.get("artifact/sales-v1.xlsx")
    is Some(FailedExcerpt(Oversized)),
  )

  // Async PDF extraction allocates a fenced extract_id; stale or mismatched IDs
  // (including after an owner round-trip) are ignored and never populate an empty store.
  let (p1, _) = pinned_model(live).update(
    live,
    ExcerptVisible(pdf_spec.cache_key()),
    emit,
    excerpt_specs=specs,
  )
  let (p_pending, _) = p1.update(
    live,
    ExcerptResolved(
      owner,
      1,
      "docs/report.pdf",
      ArtifactReply(
        @protocol.BinaryContent(
          data_base64="JVBERi0=",
          media_type="application/pdf",
          sig="etag-pdf",
        ),
      ),
    ),
    emit,
    excerpt_specs=specs,
  )
  assert_true(
    p_pending.excerpt_store.views.get(pdf_spec.cache_key())
    is Some(ExcerptPending(2)),
  )
  // Wrong extract_id is ignored
  let (p_wrong_id, _) = p_pending.update(
    live,
    ExcerptExtracted(owner, 99, pdf_spec.cache_key(), Err("stale")),
    emit,
    excerpt_specs=specs,
  )
  assert_true(
    p_wrong_id.excerpt_store.views.get(pdf_spec.cache_key())
    is Some(ExcerptPending(2)),
  )
  // Switching active_session clears the store; returning to original session leaves it empty
  // and rejects the stale async ExcerptExtracted from before the switch!
  let other_session = { ..live, active_session: "session-excerpt-2", }
  let (switched, _) = p_pending.update(
    other_session,
    ExcerptResolved(
      owner,
      1,
      "docs/report.pdf",
      ArtifactReply(@protocol.Content(content="stale", absolute="/a", sig="s")),
    ),
    emit,
    excerpt_specs=specs,
  )
  assert_true(switched.excerpt_store.files.is_empty())
  let (returned, _) = switched.update(
    live,
    ExcerptExtracted(owner, 2, pdf_spec.cache_key(), Err("late-from-old-run")),
    emit,
    excerpt_specs=specs,
  )
  assert_true(returned.excerpt_store.views.is_empty())
}

///|
test "excerpt_revision revalidates visible excerpts without flicker and replaces stale content on change" {
  let access : @cloud_client.Access = { token: "ts_rev_secret", epoch: 1, }
  let live = {
    ..base_input(),
    focused: None,
    cloud_account: Some("user-1"),
    cloud_access: Some(access),
    cloud_workspace: Some(0),
    active_session: "session-rev-1",
    archived: false,
    excerpt_revision: 0,
  }
  let owner = live.artifact_owner()
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let spec1 = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: src/budget.mbt\nstart: L1-L2",
    closed=true,
  ).unwrap()
  let spec2 = @workspace_file_ref.parse_view(
    @workspace_file_ref.ViewFenceLanguage,
    "path: src/budget.mbt\nstart: L2",
    closed=true,
  ).unwrap()
  let specs : Map[String, @workspace_file_ref.FileExcerptRef] = Map([
    (spec1.cache_key(), spec1),
    (spec2.cache_key(), spec2),
  ])

  // Turn 1: observe and settle initial file content.
  let (m1, _) = pinned_model(live).update(
    live,
    ExcerptVisible(spec1.cache_key()),
    emit,
    excerpt_specs=specs,
  )
  let (t1_ready, _) = m1.update(
    live,
    ExcerptResolved(
      owner,
      1,
      "src/budget.mbt",
      ArtifactReply(
        @protocol.Content(
          content="let x = 1\nlet y = 2",
          absolute="/workspace/src/budget.mbt",
          sig="etag-v1",
        ),
      ),
    ),
    emit,
    excerpt_specs=specs,
  )
  guard t1_ready.excerpt_store.views.get(spec1.cache_key())
    is Some(ExcerptReady(v1_content)) else {
    fail("expected v1 ready")
  }

  // Turn 2 finishes: revision bumps to 1 while a new card (spec2) becomes visible BEFORE
  // ExcerptRevisionChanged arrives. Existing view stays rendered (no flicker) while file
  // enters RevalidatingExcerpt and spec2 waits for fresh payload instead of extracting v1.
  let rev1 = { ..live, excerpt_revision: 1, }
  let (revalidating, _) = t1_ready.update(
    rev1,
    ExcerptVisible(spec2.cache_key()),
    emit,
    excerpt_specs=specs,
  )
  assert_eq(revalidating.excerpt_revision, 1)
  assert_true(
    revalidating.excerpt_store.files.get("src/budget.mbt")
    is Some(RevalidatingExcerpt(2, _, sig="etag-v1")),
  )
  // Existing view stays ready during revalidation (zero skeleton flash), while new spec2 waits.
  assert_true(
    revalidating.excerpt_store.views.get(spec1.cache_key()) ==
    Some(ExcerptReady(v1_content)),
  )
  assert_true(revalidating.excerpt_store.views.get(spec2.cache_key()) is None)

  // Resolving with CHANGED content updates BOTH spec1 and spec2 to v2.
  let (t2_ready, _) = revalidating.update(
    rev1,
    ExcerptResolved(
      owner,
      2,
      "src/budget.mbt",
      ArtifactReply(
        @protocol.Content(
          content="let x = 100\nlet y = 200",
          absolute="/workspace/src/budget.mbt",
          sig="etag-v2",
        ),
      ),
    ),
    emit,
    excerpt_specs=specs,
  )
  guard t2_ready.excerpt_store.views.get(spec1.cache_key())
    is Some(ExcerptReady(v2_content)) else {
    fail("expected v2 ready")
  }
  assert_true(v2_content != v1_content)
  assert_true(
    t2_ready.excerpt_store.views.get(spec2.cache_key()) is Some(ExcerptReady(_)),
  )

  // Revision 2 with deleted file (404) clears stale views cleanly.
  let rev2 = { ..live, excerpt_revision: 2, }
  let (revalidating2, _) = t2_ready.update(
    rev2,
    ExcerptRevisionChanged,
    emit,
    excerpt_specs=specs,
  )
  assert_true(
    revalidating2.excerpt_store.files.get("src/budget.mbt")
    is Some(RevalidatingExcerpt(3, _, sig="etag-v2")),
  )
  let (deleted, _) = revalidating2.update(
    rev2,
    ExcerptResolved(
      owner,
      3,
      "src/budget.mbt",
      ArtifactCloudError(Http(404), access),
    ),
    emit,
    excerpt_specs=specs,
  )
  assert_true(
    deleted.excerpt_store.files.get("src/budget.mbt")
    is Some(FailedExcerpt(Unavailable)),
  )
  assert_true(deleted.excerpt_store.views.get(spec1.cache_key()) is None)
  assert_true(deleted.excerpt_store.views.get(spec2.cache_key()) is None)

  // Unchanged payload on revalidation preserves ExcerptReady and retries transient ExcerptError;
  // FailedExcerpt(CloudError(Unauthorized)) is not auto-retried on revision bumps.
  let err_views = t2_ready.excerpt_store.views.copy()
  err_views[spec2.cache_key()] = ExcerptError("transient extractor failure")
  let with_err = {
    ..t2_ready,
    excerpt_store: { ..t2_ready.excerpt_store, views: err_views, },
  }
  let rev_unchanged = { ..live, excerpt_revision: 3, }
  let (reval_same, _) = with_err.update(
    rev_unchanged,
    ExcerptRevisionChanged,
    emit,
    excerpt_specs=specs,
  )
  let (settled_same, _) = reval_same.update(
    rev_unchanged,
    ExcerptResolved(
      owner,
      3,
      "src/budget.mbt",
      ArtifactReply(
        @protocol.Content(
          content="let x = 100\nlet y = 200",
          absolute="/workspace/src/budget.mbt",
          sig="etag-v2",
        ),
      ),
    ),
    emit,
    excerpt_specs=specs,
  )
  assert_true(
    settled_same.excerpt_store.views.get(spec1.cache_key()) ==
    Some(ExcerptReady(v2_content)),
  )
  assert_true(
    settled_same.excerpt_store.views.get(spec2.cache_key())
    is Some(ExcerptReady(_)),
  )
  let unauth_files = settled_same.excerpt_store.files.copy()
  unauth_files["src/budget.mbt"] = FailedExcerpt(CloudError(Unauthorized))
  let with_unauth = {
    ..settled_same,
    excerpt_store: { ..settled_same.excerpt_store, files: unauth_files, },
  }
  let rev_unauth = { ..live, excerpt_revision: 4, }
  let (after_unauth_rev, _) = with_unauth.update(
    rev_unauth,
    ExcerptRevisionChanged,
    emit,
    excerpt_specs=specs,
  )
  assert_true(
    after_unauth_rev.excerpt_store.files.get("src/budget.mbt")
    is Some(FailedExcerpt(CloudError(Unauthorized))),
  )
  // HTTP 304 / stat-match (`ArtifactUnchanged`) restores ReadyExcerpt without re-downloading,
  // preserves ExcerptReady, and still retries transient ExcerptError views.
  let err_views_304 = t2_ready.excerpt_store.views.copy()
  err_views_304[spec2.cache_key()] = ExcerptError("transient extractor failure")
  let with_err_304 = {
    ..t2_ready,
    excerpt_store: { ..t2_ready.excerpt_store, views: err_views_304, },
  }
  let rev_304 = { ..live, excerpt_revision: 5, }
  let (reval_304, _) = with_err_304.update(
    rev_304,
    ExcerptRevisionChanged,
    emit,
    excerpt_specs=specs,
  )
  assert_true(
    reval_304.excerpt_store.files.get("src/budget.mbt")
    is Some(RevalidatingExcerpt(3, _, sig="etag-v2")),
  )
  let (settled_304, _) = reval_304.update(
    rev_304,
    ExcerptResolved(owner, 3, "src/budget.mbt", ArtifactUnchanged),
    emit,
    excerpt_specs=specs,
  )
  assert_true(
    settled_304.excerpt_store.files.get("src/budget.mbt")
    is Some(ReadyExcerpt(_, sig="etag-v2")),
  )
  assert_true(
    settled_304.excerpt_store.views.get(spec1.cache_key()) ==
    Some(ExcerptReady(v2_content)),
  )
  assert_true(
    settled_304.excerpt_store.views.get(spec2.cache_key())
    is Some(ExcerptReady(_)),
  )
}
