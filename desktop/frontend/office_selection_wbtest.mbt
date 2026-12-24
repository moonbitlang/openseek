///|
fn office_selection_model() -> (Model, @fileeditor.Ctx, @common.Uri) raise {
  let model = desktop_model()
  let path = model.test_file("report.docx")
  let model = {
    ..model.with_dock_state(@dock.open_file(model.dock_state(), path)),
    right_panel_open: true,
  }
  let ctx = file_ctx(model)
  let document : @office_viewer.RenderedDocument = {
    kind: Word,
    file: path.path,
    name: "report.docx",
    surface_html: "",
    item_count: 1,
    warning: "",
    annotations: null,
  }
  let docs : Map[@common.Uri, @fileeditor.Doc] = Map([])
  docs[path] = {
    name: "report.docx",
    state: TabOffice(document~, sig="docx:1"),
    review: None,
    stale: false,
  }
  let file_panel = {
    ..model.file_panel,
    owner: Some(ctx.owner),
    placement: @fileeditor.PlacementUnknown.reconcile(ctx.placement),
    docs,
  }
  ({ ..model, file_panel, }, ctx, path)
}

///|
fn root_office_selection(
  ctx : @fileeditor.Ctx,
  path : @common.Uri,
  text : String,
) -> Msg {
  let selection : Json = {
    "schema": "office.selection.v1",
    "file": path.path,
    "format": "docx",
    "kind": "word",
    "text": text,
    "pages": [2],
    "anchors": [
      {
        "part": "word/document.xml",
        "path": "p[3]",
        "selector": "/docx/body/p[3]",
        "stability": "snapshot-relative",
        "start_utf16": 0,
        "end_utf16": text.length(),
        "page": 2,
        "text": text,
      },
    ],
  }
  FileEditor(
    @fileeditor.OfficeSelectionChanged(
      owner=ctx.owner,
      epoch=ctx.request_epoch,
      path~,
      sig="docx:1",
      selection=selection.stringify(),
    ),
  )
}

///|
test "Office selection needs confirmation and retains multiple accepted quotations" {
  let (model, ctx, path) = office_selection_model()
  assert_true(model.file_panel.office_selection_comment is None)
  let (_, pending) = update(
    test_dispatch(),
    root_office_selection(ctx, path, "First passage"),
    model,
  )
  assert_true(
    pending.active_conversation().unwrap().mentions ==
    model.active_conversation().unwrap().mentions,
  )
  assert_eq(pending.file_panel.office_selection_comment, Some(""))
  let first = pending.file_panel
    .pending_office_selection(file_ctx(pending))
    .unwrap()
  let confirm = FileEditor(@fileeditor.OfficeSelectionConfirmed(first))
  let (_, accepted) = update(test_dispatch(), confirm, pending)
  assert_true(accepted.file_panel.office_selection is None)
  assert_true(accepted.file_panel.office_selection_comment is None)
  let mentions = accepted.active_conversation().unwrap().mentions
  assert_eq(mentions.length(), 1)
  assert_true(
    @mention_context.label(mentions[0].ref_).contains("First passage"),
  )
  let (_, duplicate) = update(test_dispatch(), confirm, accepted)
  assert_true(duplicate == accepted)
  let (_, second) = update(
    test_dispatch(),
    root_office_selection(file_ctx(accepted), path, "Second passage"),
    accepted,
  )
  let preview = second.file_panel
    .pending_office_selection(file_ctx(second))
    .unwrap()
  let (_, both) = update(
    test_dispatch(),
    FileEditor(@fileeditor.OfficeSelectionConfirmed(preview)),
    second,
  )
  let mentions = both.active_conversation().unwrap().mentions
  assert_eq(mentions.length(), 2)
  assert_true(
    @mention_context.encode(mentions.map(mention => mention.ref_), "Explain").contains(
      "First passage",
    ),
  )
  assert_true(
    @mention_context.encode(mentions.map(mention => mention.ref_), "Explain").contains(
      "Second passage",
    ),
  )
}

///|
test "cancel and stale Office confirmation leave the composer unchanged" {
  let (model, ctx, path) = office_selection_model()
  let (_, first) = update(
    test_dispatch(),
    root_office_selection(ctx, path, "First passage"),
    model,
  )
  let preview = first.file_panel
    .pending_office_selection(file_ctx(first))
    .unwrap()
  let (_, second) = update(
    test_dispatch(),
    root_office_selection(ctx, path, "Second passage"),
    first,
  )
  let (_, unchanged) = update(
    test_dispatch(),
    FileEditor(@fileeditor.OfficeSelectionConfirmed(preview)),
    second,
  )
  assert_true(unchanged == second)
  let current = second.file_panel
    .pending_office_selection(file_ctx(second))
    .unwrap()
  // Identical text in another owner still cannot approve this owner's preview.
  let previous_owner = {
    ..current,
    owner: @interop.Host({
      ..current.owner.host().unwrap(),
      session: "previous",
    }),
  }
  let (_, unchanged) = update(
    test_dispatch(),
    FileEditor(@fileeditor.OfficeSelectionConfirmed(previous_owner)),
    second,
  )
  assert_true(unchanged == second)
  let (_, cancelled) = update(
    test_dispatch(),
    FileEditor(@fileeditor.OfficeSelectionDismissed(current)),
    second,
  )
  assert_true(cancelled.file_panel.office_selection is None)
  assert_true(cancelled.file_panel.office_selection_comment is None)
  assert_true(cancelled.active_conversation().unwrap().mentions.is_empty())
  let other = {
    ..ctx,
    owner: @interop.Host({ ..ctx.owner.host().unwrap(), session: "other", }),
  }
  let (_, stale) = update(
    test_dispatch(),
    root_office_selection(other, path, "Late passage"),
    cancelled,
  )
  assert_true(stale == cancelled)
  let hidden = { ..second, right_panel_open: false, }
  let (_, rejected) = update_msg(
    test_dispatch(),
    FileEditor(@fileeditor.OfficeSelectionConfirmed(current)),
    hidden,
  )
  assert_true(rejected == hidden)
}

///|
test "Office feedback pins its source and retains the annotation" {
  let (model, ctx, path) = office_selection_model()
  let (_, pending) = update(
    test_dispatch(),
    root_office_selection(ctx, path, "Original passage"),
    model,
  )
  let preview = pending.file_panel
    .pending_office_selection(file_ctx(pending))
    .unwrap()
  let changed = FileEditor(
    @fileeditor.OfficeFeedbackChanged(preview, "Explain this claim"),
  )
  let (_, drafting) = update(test_dispatch(), changed, pending)
  let (_, repeated) = update(test_dispatch(), changed, pending)
  assert_true(drafting == repeated)
  assert_eq(
    drafting.file_panel.office_selection_comment,
    Some("Explain this claim"),
  )
  // Deleting a draft leaves it present but empty and releases its source.
  for text in ["", "  "] {
    let (_, emptied) = update(
      test_dispatch(),
      FileEditor(@fileeditor.OfficeFeedbackChanged(preview, text)),
      drafting,
    )
    assert_eq(emptied.file_panel.office_selection_comment, Some(text))
    let (_, reselected) = update(
      test_dispatch(),
      root_office_selection(ctx, path, "Replacement passage"),
      emptied,
    )
    assert_eq(reselected.file_panel.office_selection_comment, Some(""))
    assert_eq(
      reselected.file_panel.office_selection.unwrap().summary.text,
      Some("Replacement passage"),
    )
  }
  let (_, pinned) = update(
    test_dispatch(),
    root_office_selection(ctx, path, "Different passage"),
    drafting,
  )
  assert_true(
    pinned.file_panel.pending_office_selection(file_ctx(pinned)).unwrap() ==
    preview,
  )
  let submit = FileEditor(
    @fileeditor.OfficeFeedbackSubmitted(
      preview,
      "Explain this claim",
      apply=false,
    ),
  )
  let (_, accepted) = update(test_dispatch(), submit, pinned)
  assert_true(accepted.file_panel.office_selection is None)
  assert_true(accepted.file_panel.office_selection_comment is None)
  let mentions = accepted.active_conversation().unwrap().mentions
  assert_eq(mentions.length(), 1)
  assert_true(
    @mention_context.label(mentions[0].ref_).contains("Explain this claim"),
  )
  guard mentions[0].ref_ is @mention_context.OfficeSelection(materialized~) else {
    fail("expected document selection")
  }
  let value = @json.parse(materialized)
  assert_true(
    value
    is {
      "comment": String("Explain this claim"),
      "selection": { "text": String("Original passage"), .. },
      "source": _,
      ..
    },
  )
  let (_, duplicate) = update(test_dispatch(), submit, accepted)
  assert_true(duplicate == accepted)
  let (_, late_change) = update(test_dispatch(), changed, accepted)
  assert_true(late_change.file_panel.office_selection_comment is None)
  let (_, stale_apply) = update(
    test_dispatch(),
    FileEditor(
      @fileeditor.OfficeFeedbackSubmitted(preview, "Stale", apply=true),
    ),
    accepted,
  )
  assert_true(stale_apply == accepted)
}

///|
test "no-op Office zoom preserves Model and file_panel identity for right_panel Input equality" {
  let (model, _, _) = office_selection_model()
  let (_, zoomed) = update(
    test_dispatch(),
    FileEditor(@fileeditor.OfficeZoomChanged("125")),
    model,
  )
  let before_input = model.right_panel_input()
  let zoomed_input = zoomed.right_panel_input()
  assert_true(before_input != zoomed_input)
  let (cmd, delegated) = delegate_file_editor_update(
    test_dispatch(),
    @fileeditor.OfficeZoomChanged("125"),
    zoomed,
  )
  assert_true(physical_equal(cmd, @cmd.none))
  assert_true(physical_equal(delegated, zoomed))
  let (_, repeated) = update(
    test_dispatch(),
    FileEditor(@fileeditor.OfficeZoomChanged("125")),
    zoomed,
  )
  assert_true(physical_equal(repeated.file_panel, zoomed.file_panel))
  assert_true(repeated.right_panel_input() == zoomed_input)
  // A distinct structurally equal Input copy remains equal by value.
  let copied_panel = { ..zoomed.file_panel, }
  let copied_input = { ..zoomed, file_panel: copied_panel, }.right_panel_input()
  assert_false(physical_equal(copied_panel, zoomed.file_panel))
  assert_true(copied_input == zoomed_input)
}
