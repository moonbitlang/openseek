///|
test "download caches preserve original UTF-8 and binary source bytes" {
  let original = b"\xef\xbb\xbfraw\r\n\xe6\x9c\x88\r\n"
  let states = [
    TabLoaded(content=try! @utf8.decode(original), sig="etag"),
    TabImage(
      url="data:image/png;base64," + @base64.encode(original),
      sig="etag",
    ),
    TabPdf(
      document={
        bytes: original,
        generation: 1,
        status: PdfFailed("preview failed"),
        page: 1,
        pages: None,
        rotation: 0,
        search: None,
        outline: [],
        password: "",
        edit_mode: false,
        text_lines: PdfTextLinesIdle,
        saving_line: None,
        pending_edits: [],
        failed_edits: [],
        known_sigs: [],
        undo_stack: [],
        redo_stack: [],
      },
      sig="etag",
    ),
  ]
  for state in states {
    let doc : Doc = { name: "file", state, review: None, stale: true, }
    let cached = doc.download_cache().unwrap()
    assert_eq(cached.0, "etag")
    assert_eq(cached.1, original)
  }
  for
    state in [
      TabLoading,
      TabBinary,
      TabOversized,
      TabReadFailed(Diagnostic("no preview")),
      TabDeleted,
      TabLoaded(content="text", sig=""),
      TabImage(url="blob:preview", sig="etag"),
    ] {
    let doc : Doc = { name: "file", state, review: None, stale: false, }
    assert_true(doc.download_cache() is None)
  }
}

///|
test "download completions are fenced by account epoch and owner" {
  let ctx = cloud_ctx("account-a", "session", 4)
  let path = ctx.resource(Relative("file.txt")).unwrap()
  let ctx = { ..ctx, active_file: Some(path), open_files: [path], }
  let (state, _) = sync(test_emit(), State::empty(), ctx)
  let (_, pending) = update(
    test_emit(),
    DownloadFile(desktop=false, path~),
    state,
    ctx,
  )
  assert_true(pending.download == Some(path))
  let failed = FileDownloaded(
    owner=ctx.owner,
    auth_epoch=4,
    generation=pending.download_generation,
    path~,
    result=Err(Diagnostic("HTTP 403")),
  )
  let (_, rejected) = update(test_emit(), failed, pending, {
    ..ctx,
    cloud_files: Some({ epoch: 5, token: "other-token", }),
  })
  assert_true(rejected == pending)
  let (_, rejected) = update(test_emit(), failed, pending, {
    ..ctx,
    owner: @interop.Cloud(account="account-b", session="session"),
  })
  assert_true(rejected == pending)
  let newer = {
    ..pending,
    download_generation: pending.download_generation + 1,
  }
  let (_, ignored) = update(test_emit(), failed, newer, ctx)
  assert_true(ignored == newer)
  let (_, shown) = update(test_emit(), failed, pending, ctx)
  assert_true(shown.download is None)
  let (retired, _) = forget_cloud_files(pending, "account-a")
  assert_true(
    !accepts_download(
      retired,
      ctx,
      ctx.owner,
      4,
      pending.download_generation,
      path,
    ),
  )
}

///|
test "Cloud session artifact URIs target scope=artifact for downloads and stats" {
  let ctx = cloud_ctx("account-a", "session", 4)
  let artifact_root = @resource.cloud_artifact_root(
    @cloud.cloud_origin, "account-a", "session",
  ).unwrap()
  let artifact = @resource.join_relative(
    artifact_root,
    Relative("speedup-v1.html"),
  )
  let nested_artifact = @resource.join_relative(
    artifact_root,
    Relative("sub/chart.svg"),
  )
  let workspace_file = ctx.resource(Relative("speedup-v1.html")).unwrap()
  assert_eq(
    ctx.cloud_file_target(artifact),
    Some((@protocol.CloudFileScope::Artifact, Relative("speedup-v1.html"))),
  )
  assert_eq(
    ctx.cloud_file_target(workspace_file),
    Some((@protocol.CloudFileScope::Workspace, Relative("speedup-v1.html"))),
  )
  assert_eq(reference_file(ctx.owner, artifact), "artifact/speedup-v1.html")
  assert_eq(
    reference_file(ctx.owner, nested_artifact),
    "scratch/artifact/sub/chart.svg",
  )
  assert_eq(reference_file(ctx.owner, workspace_file), "speedup-v1.html")
  let ctx = { ..ctx, active_file: Some(artifact), open_files: [artifact], }
  let (state, _) = sync(test_emit(), State::empty(), ctx)
  let (_, pending) = update(
    test_emit(),
    DownloadFile(desktop=false, path=artifact),
    state,
    ctx,
  )
  assert_eq(pending.download, Some(artifact))
}
