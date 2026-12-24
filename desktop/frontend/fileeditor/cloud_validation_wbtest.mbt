///|
test "Cloud version checks preserve cached content and reject retired authentication, epochs and versions" {
  let ctx = cloud_ctx("account", "session", 4)
  let path = ctx.resource(Relative("hello.txt")).unwrap()
  let ctx = { ..ctx, active_file: Some(path), open_files: [path], }
  let (base, _) = sync(test_emit(), State::empty(), ctx)
  let doc : Doc = {
    name: "hello.txt",
    state: TabLoaded(content="cached", sig="W/\"etag\""),
    review: None,
    stale: true,
  }
  let state = { ..base, docs: Map([(path, doc)]), }
  let reply = FileVersionChecked(
    owner=ctx.owner,
    epoch=state.request_epoch,
    path~,
    sig="W/\"etag\"",
    unchanged=true,
  )
  let (_, checked) = update(test_emit(), reply, state, ctx)
  assert_true(
    checked.docs.get(path)
    is Some(
      { state: TabLoaded(content="cached", sig="W/\"etag\""), stale: false, .. },
    ),
  )
  for
    reply in [
      FileVersionChecked(
        owner=ctx.owner,
        epoch=state.request_epoch - 1,
        path~,
        sig="W/\"etag\"",
        unchanged=false,
      ),
      FileVersionChecked(
        owner=@interop.Cloud(account="other", session="session"),
        epoch=state.request_epoch,
        path~,
        sig="W/\"etag\"",
        unchanged=false,
      ),
      FileVersionChecked(
        owner=ctx.owner,
        epoch=state.request_epoch,
        path~,
        sig="old-etag",
        unchanged=true,
      ),
    ] {
    let (_, ignored) = update(test_emit(), reply, state, ctx)
    assert_true(ignored == state)
  }
  let renewed = { ..ctx, cloud_files: Some({ epoch: 5, token: "new-token", }), }
  let (_, retired) = update(test_emit(), reply, state, renewed)
  assert_true(retired == state)
  let (renewed_state, _) = sync(test_emit(), state, renewed)
  let (_, ignored) = update(test_emit(), reply, renewed_state, renewed)
  assert_true(ignored == renewed_state)
  assert_true(doc.cloud_signature(test_ctx().owner) is None)
}

///|
test "unchanged Cloud PDF runtimes retain ready events while read epochs validate their content" {
  let (_, _, _, document) = pdf_fixture()
  let ctx = cloud_ctx("account", "session", 4)
  let path = ctx.resource(Relative("report.pdf")).unwrap()
  let ctx = { ..ctx, active_file: Some(path), open_files: [path], }
  let state = {
    ..State::empty(),
    owner: Some(ctx.owner),
    cloud_epoch: Some(4),
    request_epoch: 10,
    cloud_surface_epoch: 9,
    docs: Map([
      (
        path,
        {
          name: "report.pdf",
          state: TabPdf(document~, sig="etag"),
          review: None,
          stale: true,
        },
      ),
    ]),
    pdf_generation: document.generation,
  }
  let (_, ready) = update(
    test_emit(),
    PdfStateChanged(
      owner=ctx.owner,
      epoch=9,
      path~,
      sig="etag",
      generation=document.generation,
      event="{\"status\":\"ready\",\"pages\":2,\"page\":1}",
    ),
    state,
    ctx,
  )
  assert_true(pdf_in(ready, path).status is PdfReady)
  assert_false(
    ready.accepts_pdf_callback(
      ctx,
      ctx.owner,
      9,
      path,
      "etag",
      document.generation,
    ),
  )
  let (_, checked) = update(
    test_emit(),
    FileVersionChecked(
      owner=ctx.owner,
      epoch=10,
      path~,
      sig="etag",
      unchanged=true,
    ),
    ready,
    ctx,
  )
  assert_true(
    checked.accepts_pdf_callback(
      ctx,
      ctx.owner,
      9,
      path,
      "etag",
      document.generation,
    ),
  )
  assert_false(
    checked.accepts_pdf_callback(
      ctx,
      ctx.owner,
      9,
      path,
      "old-etag",
      document.generation,
    ),
  )
  assert_false(
    checked.accepts_pdf_callback(
      ctx,
      ctx.owner,
      9,
      path,
      "etag",
      document.generation - 1,
    ),
  )
  assert_false(
    checked.accepts_pdf_callback(
      { ..ctx, cloud_files: Some({ epoch: 5, token: "new-token", }), },
      ctx.owner,
      9,
      path,
      "etag",
      document.generation,
    ),
  )
}

///|
test "PDF editing is limited to the current Cloud workspace and authentication" {
  let (_, _, _, original) = pdf_fixture()
  let ctx = cloud_ctx("account", "session", 4)
  let path = ctx.resource(Relative("report.pdf")).unwrap()
  let artifact = @resource.join_relative(
    ctx.cloud_artifact_root().unwrap(),
    Relative("report.pdf"),
  )
  let other = cloud_ctx("account", "other", 4)
    .resource(Relative("report.pdf"))
    .unwrap()
  let document = { ..original, status: PdfReady, }
  let doc : Doc = {
    name: "report.pdf",
    state: TabPdf(document~, sig="etag"),
    stale: false,
    review: None,
  }
  let state = {
    ..State::empty(),
    owner: Some(ctx.owner),
    cloud_epoch: Some(4),
    docs: Map([(path, doc), (artifact, doc), (other, doc)]),
  }
  let ctx = { ..ctx, active_file: Some(path), open_files: [path], }
  assert_true(pdf_supports_edit(state, ctx, path))
  assert_false(pdf_supports_edit(state, ctx, artifact))
  assert_false(pdf_supports_edit(state, ctx, other))
  assert_false(pdf_supports_edit(state, { ..ctx, cloud_files: None, }, path))
  assert_false(
    pdf_supports_edit(
      state,
      { ..ctx, cloud_files: Some({ token: "renewed", epoch: 5, }), },
      path,
    ),
  )
}

///|
test "retiring a Cloud session forgets pending PDF writes and recovery drafts only for its files" {
  let (_, _, host_path, document) = pdf_fixture()
  let ctx = cloud_ctx("account", "session", 4)
  let path = ctx.resource(Relative("report.pdf")).unwrap()
  let other = cloud_ctx("account", "other", 4)
    .resource(Relative("report.pdf"))
    .unwrap()
  let draft : PdfDraft = {
    page: 1,
    line_id: "line",
    original: "one",
    text: "two",
  }
  let job : PdfJob = {
    owner: ctx.owner,
    epoch: 1,
    sig: "etag",
    baseline: document,
    write: Restoring(PdfHistoryUndo, after=[]),
    recheck: false,
  }
  let state = {
    ..State::empty(),
    owner: Some(ctx.owner),
    pdf_jobs: Map([(path, job)]),
    pdf_recovery: Map([(path, [draft]), (other, [draft]), (host_path, [draft])]),
  }
  let (retired, _) = forget_cloud_files(state, "account", session="session")
  assert_false(retired.pdf_jobs.contains(path))
  assert_false(retired.pdf_recovery.contains(path))
  assert_true(retired.pdf_recovery.contains(other))
  assert_true(retired.pdf_recovery.contains(host_path))
}
