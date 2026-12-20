///|
test "Cloud Office selections keep their URI identity and project workspace-relative model references" {
  let (base, _, old_path) = office_selection_fixture()
  let ctx = cloud_ctx("account", "session", 1)
  let path = ctx.resource(Relative("docs/report.docx")).unwrap()
  let ctx = { ..ctx, active_file: Some(path), open_files: [path], }
  let old = base.docs[old_path]
  let state = {
    ..base,
    owner: Some(ctx.owner),
    cloud_epoch: Some(1),
    docs: Map([(path, old)]),
  }
  let offered = state
    .offer_office_selection(
      ctx,
      office_selection_raw(path.path, "Selected passage"),
    )
    .unwrap()
  let preview = offered.pending_office_selection(ctx).unwrap()
  assert_eq(preview.owner, ctx.owner)
  assert_eq(preview.path, path)
  let materialized = @json.parse(
    preview.materialized_selection("Explain this").unwrap(),
  )
  assert_true(
    materialized
    is {
      "source": { "file": "docs/report.docx", .. },
      "comment": "Explain this",
      ..
    },
  )
  assert_eq(preview.summary.file, path.path)
  let other = {
    ..ctx,
    owner: @interop.Cloud(account="other", session="session"),
  }
  assert_true(offered.pending_office_selection(other) is None)
  let stale = {
    ..offered,
    cloud_surface_epoch: offered.cloud_surface_epoch + 1,
  }
  assert_true(stale.pending_office_selection(ctx) is None)
}

///|
test "Cloud OfficeWidthFitted uses cloud_surface_epoch across refreshes and owner switches" {
  let (base, host_ctx, old_path) = office_selection_fixture()
  let cloud_a = cloud_ctx("account", "session-a", 1)
  let path = cloud_a.resource(Relative("docs/report.docx")).unwrap()
  let cloud_a = { ..cloud_a, active_file: Some(path), open_files: [path], }
  let old = base.docs[old_path]
  let (synced_a, _) = sync(test_emit(), State::empty(), cloud_a)
  let visit1_epoch = synced_a.surface_epoch(cloud_a.owner)
  let state = { ..synced_a, docs: Map([(path, old)]), }
  // Real Cloud refresh bumps request_epoch while keeping cloud_surface_epoch
  // intact so fit-width callbacks on the unchanged mounted surface still apply.
  let (_, refreshed) = refresh_cloud_files(test_emit(), state, cloud_a)
  assert_true(refreshed.request_epoch > state.request_epoch)
  assert_eq(refreshed.surface_epoch(cloud_a.owner), visit1_epoch)
  let (_, accepted) = update(
    test_emit(),
    OfficeWidthFitted(cloud_a.owner, visit1_epoch, path, 134),
    refreshed,
    cloud_a,
  )
  assert_true(
    accepted.office_zoom_preferences.get(path) ==
    Some({ fit_width: true, fit_page: false, zoom: 134, }),
  )
  // Switching Cloud A -> Host via prepare_owner -> Cloud A must strictly
  // advance cloud_surface_epoch so Visit 1's stale callback cannot collide.
  let switched_host = accepted.prepare_owner(host_ctx.owner, [])
  assert_true(switched_host.cloud_surface_epoch > visit1_epoch)
  let (returned_a, _) = sync(test_emit(), switched_host, cloud_a)
  let visit2_epoch = returned_a.surface_epoch(cloud_a.owner)
  assert_true(visit2_epoch > visit1_epoch)
  let (_, ignored_visit1) = update(
    test_emit(),
    OfficeWidthFitted(cloud_a.owner, visit1_epoch, path, 72),
    returned_a,
    cloud_a,
  )
  assert_true(
    ignored_visit1.office_zoom_preferences.get(path) ==
    Some({ fit_width: true, fit_page: false, zoom: 134, }),
  )
  // A fresh Visit 2 callback on the restored document is accepted.
  let (_, accepted_visit2) = update(
    test_emit(),
    OfficeWidthFitted(cloud_a.owner, visit2_epoch, path, 122),
    returned_a,
    cloud_a,
  )
  assert_true(
    accepted_visit2.office_zoom_preferences.get(path) ==
    Some({ fit_width: true, fit_page: false, zoom: 122, }),
  )
  // Stale cloud_epoch must also be ignored.
  let newer_ctx = {
    ..cloud_a,
    cloud_files: Some({ ..cloud_a.cloud_files.unwrap(), epoch: 2, }),
  }
  let (_, ignored_cloud) = update(
    test_emit(),
    OfficeWidthFitted(cloud_a.owner, visit2_epoch, path, 80),
    accepted_visit2,
    newer_ctx,
  )
  assert_true(
    ignored_cloud.office_zoom_preferences.get(path) ==
    Some({ fit_width: true, fit_page: false, zoom: 122, }),
  )
  // Host OfficeWidthFitted continues to fence against request_epoch.
  let host_epoch = base.surface_epoch(host_ctx.owner)
  let (_, host_accepted) = update(
    test_emit(),
    OfficeWidthFitted(host_ctx.owner, host_epoch, old_path, 118),
    base,
    host_ctx,
  )
  assert_true(
    host_accepted.office_zoom_preferences.get(old_path) ==
    Some({ fit_width: true, fit_page: false, zoom: 118, }),
  )
  let (_, host_ignored) = update(
    test_emit(),
    OfficeWidthFitted(host_ctx.owner, host_epoch - 1, old_path, 60),
    host_accepted,
    host_ctx,
  )
  assert_true(
    host_ignored.office_zoom_preferences.get(old_path) ==
    Some({ fit_width: true, fit_page: false, zoom: 118, }),
  )
}

///|
test "forget_cloud_files purges office outlines, slide notes, slides, zoom preferences, and Markdown view modes" {
  let uri_a1 = cloud_ctx("acct-a", "sess-1", 1)
    .resource(Relative("board.pptx"))
    .unwrap()
  let art_a1 = @resource.join_relative(
    @resource.cloud_artifact_root(@cloud.cloud_origin, "acct-a", "sess-1").unwrap(),
    Relative("deck-v1.pptx"),
  )
  let uri_a2 = cloud_ctx("acct-a", "sess-2", 1)
    .resource(Relative("memo.docx"))
    .unwrap()
  let art_a2 = @resource.join_relative(
    @resource.cloud_artifact_root(@cloud.cloud_origin, "acct-a", "sess-2").unwrap(),
    Relative("report-v1.pdf"),
  )
  let uri_b1 = cloud_ctx("acct-b", "sess-1", 1)
    .resource(Relative("other.pptx"))
    .unwrap()
  let art_b1 = @resource.join_relative(
    @resource.cloud_artifact_root(@cloud.cloud_origin, "acct-b", "sess-1").unwrap(),
    Relative("keep-v1.pptx"),
  )
  let host_uri = @common.Uri::parse("file:///workspace/local.pptx")
  let owner_b1 = @interop.Cloud(account="acct-b", session="sess-1")
  let initial = {
    ..State::empty(),
    owner: Some(owner_b1),
    cloud_documents: Map([
      (@interop.Cloud(account="acct-a", session="sess-1"), Map([])),
    ]),
    office_outlines: Map([
      (uri_a1, []),
      (art_a1, []),
      (uri_a2, []),
      (art_a2, []),
      (uri_b1, []),
      (art_b1, []),
      (host_uri, []),
    ]),
    office_slide_notes: Map([
      (uri_a1, Map([(1, "secret a1")])),
      (art_a1, Map([(1, "secret art a1")])),
      (uri_a2, Map([(1, "secret a2")])),
      (art_a2, Map([(1, "secret art a2")])),
      (uri_b1, Map([(1, "keep b1")])),
      (art_b1, Map([(1, "keep art b1")])),
      (host_uri, Map([(1, "keep host")])),
    ]),
    office_slides: Map([
      (uri_a1, 3),
      (art_a1, 6),
      (uri_a2, 2),
      (art_a2, 7),
      (uri_b1, 4),
      (art_b1, 8),
      (host_uri, 5),
    ]),
    office_query: "confidential term",
    office_search_match: Some((1, 3)),
    office_zoom_preferences: Map([
      (uri_a1, { fit_width: true, fit_page: false, zoom: 100, }),
      (art_a1, { fit_width: true, fit_page: false, zoom: 100, }),
      (uri_a2, { fit_width: true, fit_page: false, zoom: 100, }),
      (art_a2, { fit_width: true, fit_page: false, zoom: 100, }),
      (uri_b1, { fit_width: true, fit_page: false, zoom: 100, }),
      (art_b1, { fit_width: true, fit_page: false, zoom: 100, }),
      (host_uri, { fit_width: true, fit_page: false, zoom: 100, }),
    ]),
    mbti_view_modes: Map([(art_a1, MbtiSource), (art_b1, MbtiSource)]),
    moon_mod_view_modes: Map([(art_a1, MoonModSource), (art_b1, MoonModSource)]),
    background_review_requests: Map([(uri_a1, 1), (uri_a2, 2), (uri_b1, 3)]),
    markdown_view_modes: Map([
      (uri_a1, MarkdownSource),
      (uri_a2, MarkdownSource),
      (uri_b1, MarkdownSource),
      (host_uri, MarkdownSource),
    ]),
  }
  // Deleting one session removes only that session's workspace and artifact entries.
  let (after_session, _) = forget_cloud_files(
    initial,
    "acct-a",
    session="sess-1",
  )
  assert_false(after_session.office_outlines.contains(uri_a1))
  assert_false(after_session.office_outlines.contains(art_a1))
  assert_false(after_session.office_slide_notes.contains(uri_a1))
  assert_false(after_session.office_slide_notes.contains(art_a1))
  assert_false(after_session.office_slides.contains(uri_a1))
  assert_false(after_session.office_slides.contains(art_a1))
  assert_false(after_session.office_zoom_preferences.contains(uri_a1))
  assert_false(after_session.office_zoom_preferences.contains(art_a1))
  assert_false(after_session.mbti_view_modes.contains(art_a1))
  assert_false(after_session.moon_mod_view_modes.contains(art_a1))
  assert_false(after_session.background_review_requests.contains(uri_a1))
  assert_true(after_session.background_review_requests.contains(uri_a2))
  assert_true(after_session.background_review_requests.contains(uri_b1))
  assert_false(after_session.markdown_view_modes.contains(uri_a1))
  assert_true(after_session.markdown_view_modes.contains(uri_a2))
  assert_true(after_session.office_slide_notes.contains(uri_a2))
  assert_true(after_session.office_slide_notes.contains(art_a2))
  assert_true(after_session.office_slide_notes.contains(uri_b1))
  assert_true(after_session.office_slide_notes.contains(art_b1))
  assert_true(after_session.mbti_view_modes.contains(art_b1))
  assert_true(after_session.office_slide_notes.contains(host_uri))
  // Full account retirement also purges already-closed sessions (uri_a2 & art_a2)
  // and clears office_query while keeping surviving other-account (uri_b1 & art_b1) and local host entries.
  let (after_account, _) = forget_cloud_files(after_session, "acct-a")
  assert_eq(after_account.office_query, "")
  assert_eq(after_account.office_search_match, None)
  assert_false(after_account.office_outlines.contains(uri_a2))
  assert_false(after_account.office_outlines.contains(art_a2))
  assert_false(after_account.office_slide_notes.contains(uri_a2))
  assert_false(after_account.office_slide_notes.contains(art_a2))
  assert_false(after_account.office_slides.contains(uri_a2))
  assert_false(after_account.office_slides.contains(art_a2))
  assert_false(after_account.office_zoom_preferences.contains(uri_a2))
  assert_false(after_account.office_zoom_preferences.contains(art_a2))
  assert_false(after_account.background_review_requests.contains(uri_a2))
  assert_true(after_account.background_review_requests.contains(uri_b1))
  assert_false(after_account.markdown_view_modes.contains(uri_a2))
  assert_true(after_account.markdown_view_modes.contains(uri_b1))
  assert_true(after_account.markdown_view_modes.contains(host_uri))
  assert_true(after_account.office_slide_notes.contains(uri_b1))
  assert_true(after_account.office_slide_notes.contains(art_b1))
  assert_true(after_account.office_slides.contains(uri_b1))
  assert_true(after_account.office_slides.contains(art_b1))
  assert_true(after_account.office_slide_notes.contains(host_uri))
  assert_true(after_account.office_slides.contains(host_uri))
}

///|
test "owner switches, credential reroots, close_document, and active cloud retirement drop stale office content" {
  let (base, host_ctx, host_path) = office_selection_fixture()
  let cloud_a = cloud_ctx("acct-a", "sess-a", 1)
  let cloud_path = cloud_a.resource(Relative("docs/board.pptx")).unwrap()
  let cloud_a = {
    ..cloud_a,
    active_file: Some(cloud_path),
    open_files: [cloud_path],
  }
  let settled_doc = base.docs[host_path]
  let preview = base
    .offer_office_selection(
      host_ctx,
      office_selection_raw(host_path.path, "Sensitive cell"),
    )
    .unwrap()
    .pending_office_selection(host_ctx)
    .unwrap()
  // Start on Host with notes, outline, zoom pref, and search query populated.
  let host_state = {
    ..base,
    owner: Some(host_ctx.owner),
    docs: Map([(host_path, settled_doc)]),
    office_outlines: Map([(host_path, []), (cloud_path, [])]),
    office_slide_notes: Map([
      (host_path, Map([(1, "host note")])),
      (cloud_path, Map([(1, "cloud note")])),
    ]),
    office_slides: Map([(host_path, 2)]),
    office_zoom_preferences: Map([
      (host_path, { fit_width: false, fit_page: false, zoom: 120, }),
    ]),
    office_query: "secret query",
    office_search_match: Some((1, 2)),
  }
  // close_document removes all 4 per-URI office maps including zoom preferences.
  let (_, closed) = close_document(
    test_emit(),
    host_state,
    host_ctx,
    host_path,
    next=None,
    was_active=true,
  )
  assert_false(closed.office_outlines.contains(host_path))
  assert_false(closed.office_slide_notes.contains(host_path))
  assert_false(closed.office_slides.contains(host_path))
  assert_false(closed.office_zoom_preferences.contains(host_path))

  // prepare_owner from Host -> Cloud drops discarded Host outlines/notes and resets office_query.
  let prepared_cloud = host_state.prepare_owner(
    cloud_a.owner,
    [cloud_path],
    cloud_epoch=1,
  )
  assert_eq(prepared_cloud.office_query, "")
  assert_eq(prepared_cloud.office_search_match, None)
  assert_false(prepared_cloud.office_outlines.contains(host_path))
  assert_false(prepared_cloud.office_slide_notes.contains(host_path))

  // Settled Cloud doc parked during Cloud -> Host switch retains its notes/outline,
  // while same-owner credential reroot (cloud_epoch 1 -> 2) retires them.
  let cloud_loaded = {
    ..prepared_cloud,
    docs: Map([(cloud_path, settled_doc)]),
    office_outlines: Map([(cloud_path, [])]),
    office_slide_notes: Map([(cloud_path, Map([(1, "cloud note")]))]),
    office_query: "cloud secret",
    excel_copy_feedback: Some({
      preview,
      generation: 1,
      format: Tsv,
      status: Copied,
    }),
  }
  let parked_to_host = cloud_loaded.prepare_owner(host_ctx.owner, [])
  assert_eq(parked_to_host.office_query, "")
  assert_true(parked_to_host.office_outlines.contains(cloud_path))
  assert_true(parked_to_host.office_slide_notes.contains(cloud_path))

  let cloud_a_epoch2 = {
    ..cloud_a,
    cloud_files: Some({ ..cloud_a.cloud_files.unwrap(), epoch: 2, }),
  }
  let (rerooted, _) = sync(test_emit(), cloud_loaded, cloud_a_epoch2)
  assert_eq(rerooted.office_query, "")
  assert_false(rerooted.office_outlines.contains(cloud_path))
  assert_false(rerooted.office_slide_notes.contains(cloud_path))

  // Active forget_cloud_files clears excel_copy_feedback too.
  let (forgotten, _) = forget_cloud_files(
    cloud_loaded,
    "acct-a",
    session="sess-a",
  )
  assert_true(forgotten.excel_copy_feedback is None)
}
