///|
test "Office navigation waits for a document and consumes only the current click" {
  let (state, ctx, path) = office_selection_fixture()
  let navigation : OfficeCitationNavigation = {
    owner: ctx.owner,
    epoch: state.request_epoch,
    generation: state.file_link_generation,
    path,
    target: WordParagraph("/docx/body/p[1]"),
  }
  let state = { ..state, office_navigation: Some(navigation), }
  let (_, done) = state.sync_office_navigation(test_emit(), ctx)
  assert_eq(done.office_navigation, None)
  assert_true(done.error is None)
  let docs = state.docs.copy()
  docs[path] = { ..docs[path], state: TabLoading, }
  let (_, loading) = { ..state, docs, }.sync_office_navigation(test_emit(), ctx)
  assert_eq(loading.office_navigation, Some(navigation))
  for
    retired in [
      { ..state, file_link_generation: state.file_link_generation + 1, },
      { ..state, request_epoch: state.request_epoch + 1, },
      {
        ..state,
        owner: Some(
          @interop.Host({ ..ctx.owner.host().unwrap(), session: "another", }),
        ),
      },
    ] {
    let (_, retired) = retired.sync_office_navigation(test_emit(), ctx)
    assert_eq(retired.office_navigation, None)
    assert_true(retired.error is None)
  }
  let (_, switched) = state.sync_office_navigation(test_emit(), {
    ..ctx,
    active_file: Some(test_file("other.docx")),
  })
  assert_eq(switched.office_navigation, None)
}

///|
test "PDF citations wait for readiness and never clamp a missing page" {
  let (state, ctx, path, pdf) = pdf_fixture()
  let navigation : OfficeCitationNavigation = {
    owner: ctx.owner,
    epoch: state.request_epoch,
    generation: state.file_link_generation,
    path,
    target: PdfPage(2),
  }
  let state = { ..state, office_navigation: Some(navigation), }
  for status in [PdfStatus::PdfLoading, PdfPasswordRequired(incorrect=false)] {
    let pending = state.with_pdf_document(path, { ..pdf, status, })
    let (_, pending) = pending.sync_office_navigation(test_emit(), ctx)
    assert_eq(pending.office_navigation, Some(navigation))
  }
  let ready = state.with_pdf_document(path, {
    ..pdf,
    status: PdfReady,
    pages: Some(2),
  })
  let (_, done) = ready.sync_office_navigation(test_emit(), ctx)
  assert_eq(done.office_navigation, None)
  assert_true(done.error is None)
  let invalid = {
    ..ready,
    office_navigation: Some({ ..navigation, target: PdfPage(3), }),
  }
  let (_, invalid) = invalid.sync_office_navigation(test_emit(), ctx)
  assert_eq(invalid.office_navigation, None)
  assert_true(invalid.error is Some(_))
  assert_eq(pdf_in(invalid, path).page, 1)
}

///|
test "stale navigation results do not show errors in a newer destination" {
  let (state, ctx, path) = office_selection_fixture()
  let navigation : OfficeCitationNavigation = {
    owner: ctx.owner,
    epoch: state.request_epoch,
    generation: state.file_link_generation,
    path,
    target: WordHeading("Missing"),
  }
  let (_, failed) = update(
    test_emit(),
    OfficeCitationLocated(navigation, false),
    state,
    ctx,
  )
  assert_true(failed.error is Some(_))
  let (_, ignored) = update(
    test_emit(),
    OfficeCitationLocated(
      { ..navigation, generation: navigation.generation - 1, },
      false,
    ),
    state,
    ctx,
  )
  assert_true(ignored.error is None)
}

///|
test "a laid-out sheet re-arms only the current Excel navigation" {
  let (state, ctx, path) = office_selection_fixture()
  let navigation : OfficeCitationNavigation = {
    owner: ctx.owner,
    epoch: state.request_epoch,
    generation: state.file_link_generation,
    path,
    target: ExcelRange(sheet="Sparse", range="A1200:B1201"),
  }
  // A loading document keeps a re-armed navigation pending, which makes the
  // re-arm observable after `update` synchronizes the navigation.
  let docs = state.docs.copy()
  docs[path] = { ..docs[path], state: TabLoading, }
  let state = { ..state, docs, }
  let (_, rearmed) = update(
    test_emit(),
    OfficeCitationLaidOut(navigation),
    state,
    ctx,
  )
  assert_eq(rearmed.office_navigation, Some(navigation))
  assert_true(rearmed.error is None)
  for
    stale in [
      { ..navigation, generation: navigation.generation - 1, },
      { ..navigation, epoch: navigation.epoch - 1, },
      { ..navigation, path: test_file("other.xlsx"), },
    ] {
    let (_, ignored) = update(
      test_emit(),
      OfficeCitationLaidOut(stale),
      state,
      ctx,
    )
    assert_eq(ignored.office_navigation, None)
    assert_true(ignored.error is None)
  }
  let (_, closed) = update(
    test_emit(),
    OfficeCitationLaidOut(navigation),
    state,
    { ..ctx, panel_open: false, },
  )
  assert_eq(closed.office_navigation, None)
}

///|
test "TabOversized preserves Office and range deep links until PreviewLargeFile confirms" {
  let base_ctx = cloud_ctx("account", "session", 1)
  let path = base_ctx.resource(Relative("reports/sales.xlsx")).unwrap()
  let other_path = base_ctx.resource(Relative("reports/other.xlsx")).unwrap()
  let code_path = base_ctx.resource(Relative("data/big.csv")).unwrap()
  let ctx = {
    ..base_ctx,
    panel_open: true,
    open_files: [path, code_path],
    active_file: Some(path),
  }
  let (state, _) = sync(test_emit(), State::empty(), ctx)
  let docs = state.docs.copy()
  docs[path] = {
    name: "sales.xlsx",
    state: TabOversized,
    review: None,
    stale: false,
  }
  let nav : OfficeCitationNavigation = {
    owner: ctx.owner,
    epoch: state.request_epoch,
    generation: state.file_link_generation,
    path,
    target: ExcelRange(sheet="Q1", range="A4:D8"),
  }
  let oversized_state = { ..state, docs, office_navigation: Some(nav), }
  // Staying on Cloud TabOversized keeps office_navigation armed without flashing OfficeCitationUnavailable.
  let (_, waiting) = oversized_state.sync_office_navigation(test_emit(), ctx)
  assert_eq(waiting.office_navigation, Some(nav))
  assert_true(waiting.error is None)
  // Stale TabOversized (e.g. pending reload of a reviewed/parked doc) also waits without clearing navigation.
  let stale_docs = state.docs.copy()
  stale_docs[path] = { ..docs[path], stale: true, }
  let (_, stale_waiting) = { ..oversized_state, docs: stale_docs, }.sync_office_navigation(
    test_emit(),
    ctx,
  )
  assert_eq(stale_waiting.office_navigation, Some(nav))
  assert_true(stale_waiting.error is None)
  // Switching tabs retires the armed navigation cleanly.
  let (_, switched) = waiting.sync_office_navigation(test_emit(), {
    ..ctx,
    active_file: Some(other_path),
  })
  assert_eq(switched.office_navigation, None)
  assert_true(switched.error is None)
  // PreviewLargeFile advances file_link_generation and re-arms office_navigation with it.
  let (_, previewing) = update(
    test_emit(),
    PreviewLargeFile(owner=ctx.owner, epoch=waiting.request_epoch, path~),
    waiting,
    ctx,
  )
  assert_eq(previewing.file_link_generation, waiting.file_link_generation + 1)
  assert_eq(
    previewing.office_navigation,
    Some({ ..nav, generation: previewing.file_link_generation, }),
  )
  assert_true(previewing.docs.get(path) is Some({ state: TabLoading, .. }))
  assert_true(previewing.error is None)
  // Local Host TabOversized has no PreviewLargeFile action, so office_navigation retires quietly.
  let (host_state, host_ctx, host_path) = office_selection_fixture()
  let host_docs = host_state.docs.copy()
  host_docs[host_path] = { ..host_docs[host_path], state: TabOversized, }
  let host_nav : OfficeCitationNavigation = {
    owner: host_ctx.owner,
    epoch: host_state.request_epoch,
    generation: host_state.file_link_generation,
    path: host_path,
    target: WordParagraph("/docx/body/p[1]"),
  }
  let (_, host_retired) = {
    ..host_state,
    docs: host_docs,
    office_navigation: Some(host_nav),
  }.sync_office_navigation(test_emit(), host_ctx)
  assert_eq(host_retired.office_navigation, None)
  assert_true(host_retired.error is None)
  // Cloud text/CSV range navigation survives TabOversized and retires when switching away or previewing.
  let code_docs = state.docs.copy()
  code_docs[code_path] = {
    name: "big.csv",
    state: TabLoading,
    review: None,
    stale: false,
  }
  let code_ctx = { ..ctx, active_file: Some(code_path), }
  let target_range : @common.Range = {
    start_line_number: 400,
    start_column: 1,
    end_line_number: 400,
    end_column: 1,
  }
  let (_, after_oversized) = update(
    test_emit(),
    FileLoaded(
      owner=code_ctx.owner,
      epoch=state.request_epoch,
      path=code_path,
      name="big.csv",
      file_link_generation=Some(state.file_link_generation),
      review_generation=None,
      range=Some(target_range),
      annotation=Some("Target row"),
      file=Oversized,
    ),
    { ..state, docs: code_docs, },
    code_ctx,
  )
  assert_eq(
    after_oversized.oversized_navigation,
    Some({
      owner: code_ctx.owner,
      epoch: state.request_epoch,
      generation: state.file_link_generation,
      path: code_path,
      range: Some(target_range),
      annotation: Some("Target row"),
    }),
  )
  // Switching tabs retires oversized_navigation cleanly.
  let retired = after_oversized.sync_oversized_navigation({
    ..code_ctx,
    active_file: Some(path),
  })
  assert_eq(retired.oversized_navigation, None)
  // Confirming PreviewLargeFile consumes oversized_navigation, bumps generation, and moves doc to TabLoading.
  let (_, reloaded) = update(
    test_emit(),
    PreviewLargeFile(
      owner=code_ctx.owner,
      epoch=after_oversized.request_epoch,
      path=code_path,
    ),
    after_oversized,
    code_ctx,
  )
  assert_eq(
    reloaded.file_link_generation,
    after_oversized.file_link_generation + 1,
  )
  assert_eq(reloaded.oversized_navigation, None)
  assert_true(reloaded.docs.get(code_path) is Some({ state: TabLoading, .. }))
  // A stale-generation Oversized reply does not arm oversized_navigation.
  let stale_docs2 = state.docs.copy()
  stale_docs2[code_path] = {
    name: "big.csv",
    state: TabLoading,
    review: None,
    stale: false,
  }
  let (_, after_stale_oversized) = update(
    test_emit(),
    FileLoaded(
      owner=code_ctx.owner,
      epoch=state.request_epoch,
      path=code_path,
      name="big.csv",
      file_link_generation=Some(state.file_link_generation - 1),
      review_generation=None,
      range=Some(target_range),
      annotation=Some("Stale row"),
      file=Oversized,
    ),
    { ..state, docs: stale_docs2, },
    code_ctx,
  )
  assert_eq(after_stale_oversized.oversized_navigation, None)
  // Clicking a second excerpt on an already-TabOversized file replaces the pending target cleanly.
  let second_range : @common.Range = {
    start_line_number: 800,
    start_column: 1,
    end_line_number: 810,
    end_column: 1,
  }
  let (_, reopened_code) = open_file(
    test_emit(),
    after_oversized,
    code_ctx,
    code_path,
    range=Some(second_range),
    annotation="Second row",
    had_active=true,
  )
  assert_eq(reopened_code.oversized_navigation, None)
  assert_true(
    reopened_code.docs.get(code_path) is Some({ state: TabLoading, .. }),
  )
  let (_, second_oversized) = update(
    test_emit(),
    FileLoaded(
      owner=code_ctx.owner,
      epoch=reopened_code.request_epoch,
      path=code_path,
      name="big.csv",
      file_link_generation=Some(reopened_code.file_link_generation),
      review_generation=None,
      range=Some(second_range),
      annotation=Some("Second row"),
      file=Oversized,
    ),
    reopened_code,
    code_ctx,
  )
  assert_eq(
    second_oversized.oversized_navigation,
    Some({
      owner: code_ctx.owner,
      epoch: reopened_code.request_epoch,
      generation: reopened_code.file_link_generation,
      path: code_path,
      range: Some(second_range),
      annotation: Some("Second row"),
    }),
  )
  // Clicking a second Office excerpt on an already-TabOversized file replaces office_navigation cleanly.
  let second_target : @office_location.Target = ExcelRange(
    sheet="Q2",
    range="B2:E9",
  )
  let (_, reopened_office) = open_file(
    test_emit(),
    waiting,
    ctx,
    path,
    range=None,
    office_target=second_target,
    had_active=true,
  )
  assert_eq(
    reopened_office.office_navigation,
    Some({
      owner: ctx.owner,
      epoch: reopened_office.request_epoch,
      generation: reopened_office.file_link_generation,
      path,
      target: second_target,
    }),
  )
  assert_true(reopened_office.docs.get(path) is Some({ state: TabLoading, .. }))
}
