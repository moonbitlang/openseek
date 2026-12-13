///|
test "late artifact responses cannot update another session or workspace" {
  let original = {
    ..base_input(),
    current_project: @resource.of_path(Local, "/one"),
  }
  let reference = "scratch/artifact/chart.html"
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (files, _) = ArtifactFileCache::empty().begin_read(
    original.artifact_owner(),
    None,
    reference,
    emit,
  )
  let model = { ..pinned_model(original), artifact_files: files, }
  let next = { ..original, active_session: "other", }
  let (ignored, _) = model.update(
    next,
    ArtifactResolved(
      original.artifact_owner(),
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
  let (loading, _) = ArtifactFileCache::empty().begin_read(
    owner,
    None,
    reference,
    emit,
  )
  let (duplicate, _) = loading.begin_read(owner, None, reference, emit)
  assert_true(duplicate == loading)
  let (ready, unauthorized) = loading.settle(
    reference,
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
  let (loading, _) = ArtifactFileCache::empty().begin_read(
    owner,
    None,
    reference,
    emit,
  )
  let (oversized, _) = loading.settle(
    reference,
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
test "Cloud artifact owners exclude Bearer tokens, track archive state, and fence stale replies" {
  let secret_token = "ts_super_secret_bearer_token"
  let access : @cloud_client.Access = { token: secret_token, epoch: 3, }
  let live = {
    ..base_input(),
    focused: None,
    cloud_account: Some("user-1"),
    cloud_access: Some(access),
    active_session: "session-cloud-1",
    archived: false,
  }
  let owner = live.artifact_owner()
  assert_true(owner.origin is CloudOrigin(account="user-1", epoch=3))
  assert_true(owner.followup_enabled)
  assert_false(owner.key().contains(secret_token))
  assert_true(owner.key().contains("user-1"))
  assert_true(owner.key().contains("session-cloud-1"))

  let archived = { ..live, archived: true, }
  let archived_owner = archived.artifact_owner()
  assert_false(archived_owner.followup_enabled)
  assert_true(archived_owner.key() != owner.key())

  let reference = "scratch/artifact/chart.html"
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let (loading, _) = ArtifactFileCache::empty().begin_read(
    owner,
    Some(access),
    reference,
    emit,
  )
  assert_true(loading.0.get(reference) is Some(LoadingArtifact))
  // Archiving or changing epoch resets the cache and drops late responses.
  let model = { ..pinned_model(live), artifact_files: loading, }
  let (after_archive, _) = model.update(
    archived,
    ArtifactResolved(
      owner,
      reference,
      ArtifactReply(
        @protocol.Content(
          content="<p>stale</p>",
          absolute="/scratch/artifact/chart.html",
          sig="etag",
        ),
      ),
    ),
    emit,
  )
  assert_true(after_archive.artifact_files.0.is_empty())

  // Invalid Cloud paths or session IDs fail closed without starting a read.
  for bad in ["../escape.html", "/etc/passwd.html"] {
    let (rejected, _) = ArtifactFileCache::empty().begin_read(
      owner,
      Some(access),
      bad,
      emit,
    )
    assert_true(rejected.0.get(bad) is Some(FailedArtifact(Unavailable)))
  }
  let bad_session = { ..live, active_session: "../bad", }.artifact_owner()
  let (rejected, _) = ArtifactFileCache::empty().begin_read(
    bad_session,
    Some(access),
    reference,
    emit,
  )
  assert_true(rejected.0.get(reference) is Some(FailedArtifact(Unavailable)))
}

///|
test "Cloud artifact reads enforce 8 MiB UTF-8 cap, retry transient errors, and report 401" {
  assert_false(utf8_byte_length_exceeds("abc", 3))
  assert_true(utf8_byte_length_exceeds("abcd", 3))
  // Each CJK character is 3 UTF-8 bytes; 2 chars = 6 bytes.
  assert_false(utf8_byte_length_exceeds("中文", 6))
  assert_true(utf8_byte_length_exceeds("中文", 5))
  // Surrogate pair (emoji) is 4 UTF-8 bytes.
  assert_false(utf8_byte_length_exceeds("🌙", 4))
  assert_true(utf8_byte_length_exceeds("🌙", 3))

  let access : @cloud_client.Access = { token: "ts_token", epoch: 2, }
  let input = {
    ..base_input(),
    focused: None,
    cloud_account: Some("user-1"),
    cloud_access: Some(access),
    active_session: "session-cloud-1",
  }
  let owner = input.artifact_owner()
  let reference = "scratch/artifact/chart.html"
  let emit : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)

  // Transient HTTP 503 is retryable and recovers on Retry.
  let (loading, _) = ArtifactFileCache::empty().begin_read(
    owner,
    Some(access),
    reference,
    emit,
  )
  let (failed_503, unauth) = loading.settle(
    reference,
    ArtifactCloudError(Http(503), access),
  )
  assert_true(unauth is None)
  assert_true(
    failed_503.0.get(reference) is Some(FailedArtifact(CloudError(Http(503)))),
  )
  assert_true(ArtifactFailure::CloudError(Http(503)).is_retryable())
  assert_false(ArtifactFailure::CloudError(Http(404)).is_retryable())
  assert_false(ArtifactFailure::Oversized.is_retryable())
  let (retrying, _) = failed_503.retry_read(
    owner,
    Some(access),
    reference,
    emit,
  )
  assert_true(retrying.0.get(reference) is Some(LoadingArtifact))
  let (recovered, _) = retrying.settle(
    reference,
    ArtifactReply(
      @protocol.Content(
        content="<h1>Recovered</h1>",
        absolute="/scratch/artifact/chart.html",
        sig="etag",
      ),
    ),
  )
  assert_true(
    recovered.0.get(reference) is Some(ReadyArtifact("<h1>Recovered</h1>")),
  )

  // Non-retryable 404 maps to Unavailable (no misleading "Try again." copy) and ignores retries.
  let (failed_404, _) = loading.settle(
    reference,
    ArtifactCloudError(Http(404), access),
  )
  assert_true(failed_404.0.get(reference) is Some(FailedArtifact(Unavailable)))
  assert_eq(
    ArtifactFailure::Unavailable.message(English),
    "Artifact unavailable",
  )
  let (unchanged, _) = failed_404.retry_read(
    owner,
    Some(access),
    reference,
    emit,
  )
  assert_true(unchanged == failed_404)

  // HTTP 409 (Busy) maps to a retryable file HTTP 409 error instead of conversation-busy copy.
  let (failed_409, _) = loading.settle(
    reference,
    ArtifactCloudError(Busy, access),
  )
  assert_true(
    failed_409.0.get(reference) is Some(FailedArtifact(CloudError(Http(409)))),
  )
  assert_true(ArtifactFailure::CloudError(Http(409)).is_retryable())

  // 401 Unauthorized emits the cloud_unauthorized callback and is non-retryable.
  let expired : Array[@cloud_client.Access] = []
  let model = { ..pinned_model(input), artifact_files: loading, }
  let (after_401, _) = model.update(
    input,
    ArtifactResolved(owner, reference, ArtifactCloudError(Unauthorized, access)),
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
