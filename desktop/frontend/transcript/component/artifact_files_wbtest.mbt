///|
test "late artifact responses cannot update another session or workspace" {
  let original = {
    ..base_input(),
    current_project: @resource.of_path(Local, "/one"),
  }
  let reference = "scratch/artifact/chart.html"
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (files, _, started) = ArtifactFileCache::empty().begin_read(
    original.artifact_owner(),
    None,
    reference,
    1,
    emit,
  )
  assert_true(started)
  let model = {
    ..pinned_model(original),
    artifact_files: files,
    next_artifact_request_id: 2,
  }
  let next = { ..original, active_session: "other", }
  let (ignored, _) = model.update(
    next,
    ArtifactResolved(
      original.artifact_owner(),
      1,
      reference,
      ArtifactReply(
        @protocol.Content(
          content="old",
          absolute="/work/page.html",
          sig="fixture",
        ),
      ),
    ),
    emit,
  )
  assert_true(ignored.artifact_files.0.is_empty())
  let same_id_other_workspace = {
    ..original,
    current_project: @resource.of_path(Local, "/two"),
  }
  assert_true(
    original.artifact_owner().key() !=
    same_id_other_workspace.artifact_owner().key(),
  )
  let (ignored, _) = model.update(
    same_id_other_workspace,
    ArtifactResolved(
      original.artifact_owner(),
      1,
      reference,
      ArtifactReply(
        @protocol.Content(
          content="old",
          absolute="/work/page.html",
          sig="fixture",
        ),
      ),
    ),
    emit,
  )
  assert_true(ignored.artifact_files.0.is_empty())
}

///|
test "one artifact read supplies all repeated references without replacing settled content" {
  let owner = {
    ..base_input(),
    current_project: @resource.of_path(Local, "/work"),
  }.artifact_owner()
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let reference = "scratch/artifact/chart.html"
  let (loading, _, started) = ArtifactFileCache::empty().begin_read(
    owner,
    None,
    reference,
    1,
    emit,
  )
  assert_true(started)
  let (duplicate, _, dup_started) = loading.begin_read(
    owner,
    None,
    reference,
    2,
    emit,
  )
  assert_false(dup_started)
  assert_true(duplicate == loading)
  let (ready, unauthorized) = loading.settle(
    reference,
    1,
    ArtifactReply(
      @protocol.Content(
        content="first",
        absolute="/work/page.html",
        sig="fixture",
      ),
    ),
  )
  assert_true(unauthorized is None)
  assert_true(ready.0.get(reference) is Some(ReadyArtifact("first")))
  let (late, _) = ready.settle(
    reference,
    1,
    ArtifactReply(
      @protocol.Content(
        content="late",
        absolute="/work/page.html",
        sig="fixture",
      ),
    ),
  )
  assert_true(late == ready)
}

///|
test "artifact failures localize across locales while preserving raw read errors" {
  let owner = {
    ..base_input(),
    current_project: @resource.of_path(Local, "/work"),
  }.artifact_owner()
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let reference = "scratch/artifact/large.html"
  let (loading, _, _) = ArtifactFileCache::empty().begin_read(
    owner,
    None,
    reference,
    1,
    emit,
  )
  let (oversized, _) = loading.settle(
    reference,
    1,
    ArtifactReply(@protocol.Oversized),
  )
  assert_true(oversized.0.get(reference) is Some(FailedArtifact(Oversized)))
  assert_eq(
    ArtifactFailure::Oversized.message(English),
    "File exceeds the 8 MiB preview limit",
  )
  assert_eq(
    ArtifactFailure::Oversized.message(SimplifiedChinese),
    "文件超过 8 MiB 预览限制",
  )
  assert_eq(
    ArtifactFailure::ReadError("disk error").message(Japanese),
    "disk error",
  )
}

///|
test "Cloud artifact owners exclude Bearer tokens, fence ABA archive/unarchive and epoch changes" {
  let secret_token = "ts_super_secret_bearer_token"
  let access : @cloud_client.Access = { token: secret_token, epoch: 3, }
  let live = {
    ..base_input(),
    focused: None,
    cloud_account: Some("user-1"),
    cloud_access: Some(access),
    cloud_workspace: Some(0),
    active_session: "session-cloud-1",
    archived: false,
  }
  let owner = live.artifact_owner()
  assert_true(
    owner.origin is CloudOrigin(account="user-1", epoch=3, workspace=Some(0)),
  )
  assert_true(owner.followup_enabled)
  assert_false(owner.key().contains(secret_token))
  assert_true(owner.key().contains("user-1"))
  assert_true(owner.key().contains("session-cloud-1"))
  let missing = { ..live, cloud_workspace: None, }
  let origin = missing.artifact_owner().origin
  assert_true(origin.cloud_target("docs/diagram.png") is None)
  assert_true(
    origin.cloud_target("scratch/artifact/plot.png")
    is Some(("plot.png", Artifact)),
  )
  assert_true(
    owner.origin.cloud_target("docs/diagram.png")
    is Some(("docs/diagram.png", Workspace)),
  )
  let rebuilt = { ..live, cloud_workspace: Some(1), }
  assert_true(rebuilt.image_owner() != live.image_owner())

  let archived = { ..live, archived: true, }
  let archived_owner = archived.artifact_owner()
  assert_false(archived_owner.followup_enabled)
  assert_true(archived_owner.key() != owner.key())

  let reference = "scratch/artifact/chart.html"
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  // Drive real Model::update through ABA: live (req 1) -> archived -> live (req 2).
  let (loading1, _) = pinned_model(live).update(
    live,
    ArtifactRequested(reference),
    emit,
  )
  assert_true(
    loading1.artifact_files.0.get(reference) is Some(LoadingArtifact(1)),
  )
  let (after_archive, _) = loading1.update(
    archived,
    ArtifactResolved(
      owner,
      1,
      reference,
      ArtifactReply(
        @protocol.Content(
          content="<p>stale-archived</p>",
          absolute="/scratch/artifact/chart.html",
          sig="etag",
        ),
      ),
    ),
    emit,
  )
  assert_true(after_archive.artifact_files.0.is_empty())
  // Returning to the identical `live` owner mints request_id = 2; stale req 1 is dropped!
  let (loading2, _) = after_archive.update(
    live,
    ArtifactRequested(reference),
    emit,
  )
  assert_true(
    loading2.artifact_files.0.get(reference) is Some(LoadingArtifact(2)),
  )
  let (after_stale_aba, _) = loading2.update(
    live,
    ArtifactResolved(owner, 1, reference, ArtifactCloudError(Http(503), access)),
    emit,
  )
  assert_true(
    after_stale_aba.artifact_files.0.get(reference) is Some(LoadingArtifact(2)),
  )
  let (after_fresh_aba, _) = after_stale_aba.update(
    live,
    ArtifactResolved(
      owner,
      2,
      reference,
      ArtifactReply(
        @protocol.Content(
          content="<p>fresh</p>",
          absolute="/scratch/artifact/chart.html",
          sig="etag",
        ),
      ),
    ),
    emit,
  )
  assert_true(
    after_fresh_aba.artifact_files.0.get(reference)
    is Some(ReadyArtifact("<p>fresh</p>")),
  )

  // Epoch change resets cache and drops late responses (including stale 401 without expiring!).
  let newer_access : @cloud_client.Access = { token: "ts_newer", epoch: 4, }
  let newer_epoch = { ..live, cloud_access: Some(newer_access), }
  let stale_expired : Array[@cloud_client.Access] = []
  let (after_epoch, _) = loading1.update(
    newer_epoch,
    ArtifactResolved(
      owner,
      1,
      reference,
      ArtifactCloudError(Unauthorized, access),
    ),
    emit,
    cloud_unauthorized=@cmd.Emit(a => {
      stale_expired.push(a)
      @cmd.none
    }),
  )
  assert_true(after_epoch.artifact_files.0.is_empty())
  assert_true(stale_expired.is_empty())

  // Invalid Cloud paths, invalid session IDs, missing/mismatched access, and NoOrigin fail closed.
  for bad in ["../escape.html", "/etc/passwd.html"] {
    let (rejected, _, started) = ArtifactFileCache::empty().begin_read(
      owner,
      Some(access),
      bad,
      1,
      emit,
    )
    assert_false(started)
    assert_true(rejected.0.get(bad) is Some(FailedArtifact(Unavailable)))
  }
  for bad_sid in ["", ".", "..", "../bad", "a\\b"] {
    let bad_session = { ..live, active_session: bad_sid, }.artifact_owner()
    let (rejected, _, started) = ArtifactFileCache::empty().begin_read(
      bad_session,
      Some(access),
      reference,
      1,
      emit,
    )
    assert_false(started)
    assert_true(rejected.0.get(reference) is Some(FailedArtifact(Unavailable)))
  }
  let (missing_access, _, started_none) = ArtifactFileCache::empty().begin_read(
    owner,
    None,
    reference,
    1,
    emit,
  )
  assert_false(started_none)
  assert_true(
    missing_access.0.get(reference) is Some(FailedArtifact(Unavailable)),
  )
  let (mismatched_epoch, _, started_mismatch) = ArtifactFileCache::empty().begin_read(
    owner,
    Some(newer_access),
    reference,
    1,
    emit,
  )
  assert_false(started_mismatch)
  assert_true(
    mismatched_epoch.0.get(reference) is Some(FailedArtifact(Unavailable)),
  )
  let no_origin = { ..live, cloud_access: None, }.artifact_owner()
  assert_true(no_origin.origin is NoOrigin)
  let (no_origin_res, _, _) = ArtifactFileCache::empty().begin_read(
    no_origin,
    None,
    reference,
    1,
    emit,
  )
  assert_true(
    no_origin_res.0.get(reference) is Some(FailedArtifact(Unavailable)),
  )
  // Non-`scratch/artifact/` workspace-relative paths also start reads cleanly.
  let (custom_path, _, custom_started) = ArtifactFileCache::empty().begin_read(
    owner,
    Some(access),
    "reports/chart.svg",
    1,
    emit,
  )
  assert_true(custom_started)
  assert_true(
    custom_path.0.get("reports/chart.svg") is Some(LoadingArtifact(1)),
  )
}

///|
test "Cloud artifact reads enforce 8 MiB UTF-8 cap, retry via Model::update, and map HTTP failures" {
  assert_false(utf8_byte_length_exceeds("abc", 3))
  assert_true(utf8_byte_length_exceeds("abcd", 3))
  assert_false(utf8_byte_length_exceeds("中文", 6))
  assert_true(utf8_byte_length_exceeds("中文", 5))
  assert_false(utf8_byte_length_exceeds("🌙", 4))
  assert_true(utf8_byte_length_exceeds("🌙", 3))

  let access : @cloud_client.Access = { token: "ts_token", epoch: 2, }
  let input = {
    ..base_input(),
    focused: None,
    cloud_account: Some("user-1"),
    cloud_access: Some(access),
    cloud_workspace: Some(0),
    active_session: "session-cloud-1",
  }
  let owner = input.artifact_owner()
  let reference = "scratch/artifact/chart.html"
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)

  // Real >8 MiB Content payload settles to Oversized.
  let (loading_big, _, _) = ArtifactFileCache::empty().begin_read(
    owner,
    Some(access),
    reference,
    1,
    emit,
  )
  let oversized_content = "a".repeat(ArtifactMaxBytes + 1)
  let (settled_big, _) = loading_big.settle(
    reference,
    1,
    ArtifactReply(
      @protocol.Content(
        content=oversized_content,
        absolute="/scratch/artifact/chart.html",
        sig="etag",
      ),
    ),
  )
  assert_true(settled_big.0.get(reference) is Some(FailedArtifact(Oversized)))

  // Binary and BinaryContent settle to PreviewUnavailable.
  let (settled_bin, _) = loading_big.settle(
    reference,
    1,
    ArtifactReply(@protocol.Binary),
  )
  assert_true(
    settled_bin.0.get(reference) is Some(FailedArtifact(PreviewUnavailable)),
  )
  let (settled_bin_content, _) = loading_big.settle(
    reference,
    1,
    ArtifactReply(
      @protocol.BinaryContent(
        data_base64="AA==",
        media_type="image/png",
        sig="etag",
      ),
    ),
  )
  assert_true(
    settled_bin_content.0.get(reference)
    is Some(FailedArtifact(PreviewUnavailable)),
  )

  // Transient HTTP 503 is retryable and recovers through Model::update(ArtifactRetryRequested).
  let (loading_m, _) = pinned_model(input).update(
    input,
    ArtifactRequested(reference),
    emit,
  )
  let (failed_503_m, _) = loading_m.update(
    input,
    ArtifactResolved(owner, 1, reference, ArtifactCloudError(Http(503), access)),
    emit,
  )
  assert_true(
    failed_503_m.artifact_files.0.get(reference)
    is Some(FailedArtifact(CloudError(Http(503)))),
  )
  assert_true(ArtifactFailure::CloudError(Http(503)).is_retryable())
  assert_true(ArtifactFailure::CloudError(Http(408)).is_retryable())
  assert_true(ArtifactFailure::CloudError(Http(429)).is_retryable())
  assert_true(ArtifactFailure::CloudError(Unreachable).is_retryable())
  assert_true(ArtifactFailure::CloudError(Malformed).is_retryable())
  assert_false(ArtifactFailure::CloudError(Http(403)).is_retryable())
  assert_false(ArtifactFailure::CloudError(Http(404)).is_retryable())
  assert_false(ArtifactFailure::Oversized.is_retryable())
  let (retrying_m, _) = failed_503_m.update(
    input,
    ArtifactRetryRequested(reference),
    emit,
  )
  assert_true(
    retrying_m.artifact_files.0.get(reference) is Some(LoadingArtifact(2)),
  )
  let (recovered_m, _) = retrying_m.update(
    input,
    ArtifactResolved(
      owner,
      2,
      reference,
      ArtifactReply(
        @protocol.Content(
          content="<h1>Recovered</h1>",
          absolute="/scratch/artifact/chart.html",
          sig="etag",
        ),
      ),
    ),
    emit,
  )
  assert_true(
    recovered_m.artifact_files.0.get(reference)
    is Some(ReadyArtifact("<h1>Recovered</h1>")),
  )

  // HTTP 413 maps to Oversized; non-retryable 400/403/404 map to Unavailable (no "Try again." copy).
  let (failed_413, _) = loading_big.settle(
    reference,
    1,
    ArtifactCloudError(Http(413), access),
  )
  assert_true(failed_413.0.get(reference) is Some(FailedArtifact(Oversized)))
  for code in [400, 403, 404] {
    let (failed_code, _) = loading_big.settle(
      reference,
      1,
      ArtifactCloudError(Http(code), access),
    )
    assert_true(
      failed_code.0.get(reference) is Some(FailedArtifact(Unavailable)),
    )
    let (unchanged, _, retry_started) = failed_code.retry_read(
      owner,
      Some(access),
      reference,
      2,
      emit,
    )
    assert_false(retry_started)
    assert_true(unchanged == failed_code)
  }

  // HTTP 409 (Busy) maps to a retryable file HTTP 409 error instead of conversation-busy copy.
  let (failed_409, _) = loading_big.settle(
    reference,
    1,
    ArtifactCloudError(Busy, access),
  )
  assert_true(
    failed_409.0.get(reference) is Some(FailedArtifact(CloudError(Http(409)))),
  )
  assert_true(ArtifactFailure::CloudError(Http(409)).is_retryable())

  // 401 Unauthorized emits the cloud_unauthorized callback and is non-retryable.
  let expired : Array[@cloud_client.Access] = []
  let (after_401, _) = loading_m.update(
    input,
    ArtifactResolved(
      owner,
      1,
      reference,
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
    after_401.artifact_files.0.get(reference)
    is Some(FailedArtifact(CloudError(Unauthorized))),
  )
  assert_false(ArtifactFailure::CloudError(Unauthorized).is_retryable())
}

///|
test "after-render artifact context reads latest synced theme, locale, and font size" {
  let initial = {
    ..base_input(),
    dark_mode: false,
    locale: @i18n.English,
    font_size: 15,
  }
  let fallback = artifact_host_context(initial)
  let synced : Ref[ArtifactHostContext?] = Ref(None)
  // Before the first view pass populates `synced`, falls back to `update`'s input.
  assert_true(resolve_artifact_host_context(Some(synced), fallback) == fallback)
  // Once `view4` advances the host context ahead of a queued `after_render`
  // callback, the callback sees the latest theme/locale/font size instead of
  // rolling frames back to the stale pre-change snapshot.
  let updated = artifact_host_context({
    ..initial,
    dark_mode: true,
    locale: @i18n.SimplifiedChinese,
    font_size: 16,
  })
  synced.val = Some(updated)
  assert_true(resolve_artifact_host_context(Some(synced), fallback) == updated)
  assert_true(resolve_artifact_host_context(None, fallback) == fallback)
}
