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
test "Cloud OfficeWidthFitted uses cloud_surface_epoch across request_epoch refreshes" {
  let (base, _, old_path) = office_selection_fixture()
  let ctx = cloud_ctx("account", "session", 1)
  let path = ctx.resource(Relative("docs/report.docx")).unwrap()
  let ctx = { ..ctx, active_file: Some(path), open_files: [path], }
  let old = base.docs[old_path]
  let state = {
    ..base,
    owner: Some(ctx.owner),
    cloud_epoch: Some(1),
    request_epoch: 5,
    cloud_surface_epoch: 2,
    docs: Map([(path, old)]),
  }
  // A Cloud file refresh bumps request_epoch while keeping cloud_surface_epoch
  // intact when the mounted surface did not remount.
  let refreshed = { ..state, request_epoch: 6, }
  let (_, accepted) = update(
    test_emit(),
    OfficeWidthFitted(ctx.owner, 2, path, 134),
    refreshed,
    ctx,
  )
  assert_true(
    accepted.office_zoom_preferences.get(path) ==
    Some({ fit_width: true, fit_page: false, zoom: 134, }),
  )
  // Stale cloud_surface_epoch must be ignored.
  let (_, ignored_stale) = update(
    test_emit(),
    OfficeWidthFitted(ctx.owner, 1, path, 90),
    accepted,
    ctx,
  )
  assert_true(
    ignored_stale.office_zoom_preferences.get(path) ==
    Some({ fit_width: true, fit_page: false, zoom: 134, }),
  )
  // Stale cloud_epoch must also be ignored.
  let newer_ctx = {
    ..ctx,
    cloud_files: Some({ ..ctx.cloud_files.unwrap(), epoch: 2, }),
  }
  let (_, ignored_cloud) = update(
    test_emit(),
    OfficeWidthFitted(ctx.owner, 2, path, 80),
    accepted,
    newer_ctx,
  )
  assert_true(
    ignored_cloud.office_zoom_preferences.get(path) ==
    Some({ fit_width: true, fit_page: false, zoom: 134, }),
  )
}
