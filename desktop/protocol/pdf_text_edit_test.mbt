///|
test "PDF text inspect and edit protocol payloads and replies round-trip JSON" {
  let inspect_req : @protocol.InspectPdfTextPayload = {
    path: "/workspace/docs/report.pdf",
  }
  let decoded_inspect : @protocol.InspectPdfTextPayload = @json.from_json(
    inspect_req.to_json(),
  )
  assert_eq(decoded_inspect, inspect_req)
  let span0 : @protocol.PdfEditableSpan = {
    carets: [(0, 72.0), (1, 87.5)],
    line_index: 0,
    text: "OpenSeek ",
    min_y: 705.5,
    max_y: 728.62,
  }
  let span1 = { ..span0, text: "PDF preview", }
  let line : @protocol.PdfEditableLine = {
    page: 1,
    block_id: "a",
    bounds: (74.0, 685.5, 286.52, 728.62),
    text: "OpenSeek PDF preview",
    spans: [span0, span1],
    editable: true,
  }
  for
    reply in (
      [
        PdfTextLines(sig="100:0:100:0:2048", lines=[line]),
        PdfTextEncrypted,
        PdfTextInspectFailed(message="corrupt xref"),
      ] : Array[@protocol.InspectPdfTextReply]) {
    let decoded : @protocol.InspectPdfTextReply = @json.from_json(
      reply.to_json(),
    )
    assert_eq(decoded, reply)
  }
  let edit_req : @protocol.EditPdfTextPayload = {
    path: "/workspace/docs/report.pdf",
    expected_sig: "100:0:100:0:2048",
    page: 1,
    block_id: line.block_id,
    segments: ["OpenSeek ", "PDF edited"],
  }
  let decoded_edit : @protocol.EditPdfTextPayload = @json.from_json(
    edit_req.to_json(),
  )
  assert_eq(decoded_edit, edit_req)
  let typst_patch : @protocol.PdfTypstFilePatch = {
    path: "/workspace/docs/report.typ",
    source_file: "docs/report.typ",
    before_sha256: "aaaa",
    after_sha256: "bbbb",
    hunks: [
      {
        before_start: 12,
        after_start: 12,
        before: "OpenSeek PDF preview",
        after: "OpenSeek PDF edited",
      },
    ],
  }
  for
    request in (
      [
        ReplaceText(edit_req, workspace=None),
        ReplaceText(edit_req, workspace=Some("/workspace")),
        RestoreSnapshot(
          path=edit_req.path,
          workspace=None,
          expected_sig=edit_req.expected_sig,
          data_base64="JVBERi0xLjQK",
          change=None,
          typst_restore=None,
        ),
        RestoreSnapshot(
          path=edit_req.path,
          workspace=Some("/workspace"),
          expected_sig=edit_req.expected_sig,
          data_base64="JVBERi0xLjQK",
          change=Some({
            page: 1,
            block_id: "a",
            original: "New",
            updated: "Old",
            typst_sources: ["report.typ"],
          }),
          typst_restore=Some({ direction: TypstUndo, patches: [typst_patch], }),
        ),
        RestoreSnapshot(
          path=edit_req.path,
          workspace=Some("/workspace"),
          expected_sig=edit_req.expected_sig,
          data_base64="JVBERi0xLjQK",
          change=None,
          typst_restore=Some({ direction: TypstRedo, patches: [typst_patch], }),
        ),
      ] : Array[@protocol.PdfWriteRequest]) {
    let decoded : @protocol.PdfWriteRequest = @json.from_json(request.to_json())
    assert_eq(decoded, request)
  }
  guard edit_req.to_json() is Object(fields) else { fail("edit shape") }
  fields["kind"] = "replace"
  fields["segments"] = []
  let missing : @protocol.PdfWriteRequest? = Some(
    @json.from_json(Json::object(fields)),
  ) catch {
    _ => None
  }
  assert_true(missing is None)
  let deletion = { ..edit_req, segments: [""], }
  assert_true(
    deletion.to_json()
    is { "segments": [String("")], "block_id": String("a"), .. },
  )
  let roundtrip : @protocol.EditPdfTextPayload = @json.from_json(
    deletion.to_json(),
  )
  assert_eq(roundtrip, deletion)
  for
    invalid in [
      { ..line, bounds: (1.0, 1.0, 0.0, 0.0), },
      { ..line, block_id: "", },
    ] {
    let bad : @protocol.PdfEditableLine? = Some(
      @json.from_json(invalid.to_json()),
    ) catch {
      _ => None
    }
    assert_true(bad is None)
  }
  for
    reply in (
      [
        PdfTextSaved(
          data_base64="JVBERi0xLjQK",
          sig="101:0:101:0:2100",
          lines=[line],
          typst_sync=NoTypstSource,
        ),
        PdfTextSaved(
          data_base64="JVBERi0xLjQK",
          sig="101:0:101:0:2100",
          lines=[line],
          typst_sync=TypstSynced(patches=[typst_patch]),
        ),
        PdfTextSaved(
          data_base64="JVBERi0xLjQK",
          sig="101:0:101:0:2100",
          lines=[line],
          typst_sync=TypstFallback(source_files=["docs/report.typ"]),
        ),
        PdfTextPreview(
          data_base64="JVBERi0xLjQK",
          block=Some(line),
          dirty_rect=line.bounds,
        ),
        PdfTextPreview(
          data_base64="JVBERi0xLjQK",
          block=None,
          dirty_rect=line.bounds,
        ),
        PdfTextConflict(current_sig=Some("102:0:102:0:2048")),
        PdfTextConflict(current_sig=None),
        PdfTextRefused(message="missing glyph U+539F"),
      ] : Array[@protocol.EditPdfTextReply]) {
    let decoded : @protocol.EditPdfTextReply = @json.from_json(reply.to_json())
    assert_eq(decoded, reply)
  }
  for
    dir in ([TypstUndo, TypstRedo] : Array[@protocol.PdfTypstRestoreDirection]) {
    let decoded : @protocol.PdfTypstRestoreDirection = @json.from_json(
      dir.to_json(),
    )
    assert_eq(decoded, dir)
  }
  let bad_dir : @protocol.PdfTypstRestoreDirection? = Some(
    @json.from_json(("sideways" : Json)),
  ) catch {
    _ => None
  }
  assert_true(bad_dir is None)
  let fractional_hunk : Json = {
    "before_start": 12.5,
    "after_start": 12,
    "before": "a",
    "after": "b",
  }
  let bad_hunk : @protocol.PdfTypstHunk? = Some(
    @json.from_json(fractional_hunk),
  ) catch {
    _ => None
  }
  assert_true(bad_hunk is None)
}

///|
test "workspace create requires an explicit null revision on the wire" {
  let create : @protocol.WorkspaceChange = {
    path: "nested/record.jsonl",
    expected_sig: None,
    data_base64: "",
  }
  assert_true(ToJson::to_json(create) is { "expected_sig": Null, .. })
  let replace = { ..create, expected_sig: Some("v1"), }
  assert_true(
    ToJson::to_json(replace) is { "expected_sig": String("v1"), .. },
    msg=ToJson::to_json(replace).stringify(),
  )
  for item in [create, replace] {
    let copy : @protocol.WorkspaceChange = @json.from_json(
      ToJson::to_json(item),
    )
    assert_eq(copy.expected_sig, item.expected_sig)
  }
}
