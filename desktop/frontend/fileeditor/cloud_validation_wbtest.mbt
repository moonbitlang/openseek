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
fn cloud_pdf_fixture() -> (State, Ctx, @common.Uri) raise {
  let (_, _, _, pdf) = pdf_fixture()
  let ctx = cloud_ctx("account", "session", 4)
  let path = ctx.resource(Relative("report.pdf")).unwrap()
  let document = {
    ..pdf,
    status: PdfReady,
    edit_mode: true,
    text_lines: PdfTextLinesReady([
      pdf_test_line(1, "a", "Alpha", 10, 20, 50, 35),
    ]),
  }
  let doc : Doc = {
    name: "report.pdf",
    state: TabPdf(document~, sig="a"),
    stale: false,
    review: None,
  }
  let state = {
    ..State::empty(),
    owner: Some(ctx.owner),
    cloud_epoch: Some(4),
    docs: Map([(path, doc)]),
    pdf_generation: pdf.generation,
  }
  (state, { ..ctx, active_file: Some(path), open_files: [path], }, path)
}

///|
test "PDF editing is limited to the current Cloud workspace and authentication" {
  let (state, ctx, path) = cloud_pdf_fixture()
  let artifact = @resource.join_relative(
    ctx.cloud_artifact_root().unwrap(),
    Relative("report.pdf"),
  )
  let other = cloud_ctx("account", "other", 4)
    .resource(Relative("report.pdf"))
    .unwrap()
  state.docs[artifact] = state.docs[path]
  state.docs[other] = state.docs[path]
  assert_true(pdf_supports_edit(state, ctx, path))
  assert_false(
    pdf_supports_edit(state, { ..ctx, cloud_scheduled: true, }, path),
  )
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
  let (state, ctx, path) = cloud_pdf_fixture()
  let host_path = test_file("report.pdf")
  let document = pdf_in(state, path)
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
    workspace: ctx.root(),
    epoch: 1,
    sig: "etag",
    baseline: document,
    write: Restoring(PdfHistoryUndo, after=[]),
    recheck: false,
  }
  let state = {
    ..state,
    pdf_jobs: Map([(path, job)]),
    pdf_recovery: Map([(path, [draft]), (other, [draft]), (host_path, [draft])]),
  }
  let (retired, _) = forget_cloud_files(state, "account", session="session")
  let ready = Msg::PdfCloudWrite(
    path~,
    job~,
    page=1,
    action=Commit(document.bytes, [], NoTypstSource, []),
  )
  let upload = (s : State) => {
    s.cloud_pdf_write(test_emit(), ready, "account", "live")
  }
  assert_false(physical_equal(upload(state), @cmd.none))
  assert_true(physical_equal(upload(retired), @cmd.none))
  let (signed_out, _) = forget_cloud_files(state, "account")
  assert_true(physical_equal(upload(signed_out), @cmd.none))
  assert_false(retired.pdf_jobs.contains(path))
  assert_false(retired.pdf_recovery.contains(path))
  assert_true(retired.pdf_recovery.contains(other))
  assert_true(retired.pdf_recovery.contains(host_path))
}

///|
test "Cloud saves during validation and keeps pending undo across conversations" {
  let (state, ctx, path) = cloud_pdf_fixture()
  let (_, refreshing) = update(
    test_emit(),
    RunSettled(owner=ctx.owner),
    state,
    ctx,
  )
  assert_true(refreshing.docs[path].stale)
  let (_, saving) = update_pdf(
    refreshing,
    ctx,
    PdfTextEditCommitted(owner=ctx.owner, epoch=0, path~, generation=7, edit={
      path: path.path,
      expected_sig: "a",
      page: 1,
      block_id: "a",
      segments: ["Beta"],
    }),
  )
  assert_eq(saving.pdf_write(path).queue().length(), 1)
  let finish = saving.pdf_jobs[path].finished(
    path,
    1,
    Ok({ bytes: b"%PDF-b", sig: "b", lines: [], typst_sync: NoTypstSource, }),
  )
  let (_, saved) = update_pdf(saving, ctx, finish)
  assert_false(pdf_in(saved, path).matches_sig("b", "a"))
  let (_, queued) = update_pdf(saving, ctx, PdfEditUndoRequested)
  let other = cloud_ctx("account", "other", 4)
  let (switched, _) = sync(test_emit(), queued, other)
  let (_, background) = update_pdf(switched, other, finish)
  assert_true(background.pdf_write(path) is Restoring(PdfHistoryUndo, ..))
}
