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
    span_index: 0,
    line_index: 0,
    text: "OpenSeek ",
    min_x: 72.0,
    min_y: 705.5,
    max_x: 156.0,
    max_y: 728.62,
    baseline_x: 72.0,
    baseline_y: 710.0,
    font_size_user: 20.0,
    font_weight: 700,
    font_family: "STSongti-SC-Bold",
    is_monospace: false,
    is_italic: false,
    text_color: Some("#1e3a8a"),
  }
  let span1 : @protocol.PdfEditableSpan = {
    carets: [(0, 156.0)],
    span_index: 1,
    line_index: 0,
    text: "PDF preview",
    min_x: 156.0,
    min_y: 707.0,
    max_x: 286.52,
    max_y: 725.0,
    baseline_x: 156.0,
    baseline_y: 710.0,
    font_size_user: 16.0,
    font_weight: 500,
    font_family: "FiraCode-Medium",
    is_monospace: true,
    is_italic: false,
    text_color: Some("#e2e8f0"),
  }
  let line : @protocol.PdfEditableLine = {
    page: 1,
    source: [
      { id: "p1:s0:o3-3:l0", text: "OpenSeek PDF", },
      { id: "p1:s0:o5-5:l1", text: "preview", },
    ],
    min_x: 72.0,
    min_y: 685.5,
    max_x: 286.52,
    max_y: 728.62,
    trimmed_min_x: 74.0,
    trimmed_min_y: 685.5,
    trimmed_max_x: 286.52,
    trimmed_max_y: 728.62,
    baseline_x: 72.0,
    baseline_y: 710.0,
    text: "OpenSeek PDF preview",
    spans: [span0, span1],
    is_multiline_paragraph: true,
    wrap_width_user: 214.52,
    line_leading_user: 24.0,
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
    source: line.source,
    segments: [
      { span_index: Some(0), text: "OpenSeek ", },
      { span_index: Some(1), text: "PDF edited", },
    ],
    wrap_width_user: Some(214.52),
    line_leading_user: Some(24.0),
  }
  let decoded_edit : @protocol.EditPdfTextPayload = @json.from_json(
    edit_req.to_json(),
  )
  assert_eq(decoded_edit, edit_req)
  for
    request in (
      [
        ReplaceText(edit_req),
        RestoreSnapshot(
          path=edit_req.path,
          expected_sig=edit_req.expected_sig,
          data_base64="JVBERi0xLjQK",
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
  let deletion = { ..edit_req, segments: [{ span_index: Some(0), text: "", }], }
  assert_eq(deletion.replacement_text(), "")
  let roundtrip : @protocol.EditPdfTextPayload = @json.from_json(
    deletion.to_json(),
  )
  assert_eq(roundtrip, deletion)
  for invalid in [{ ..line, max_x: 0.0, }, { ..line, source: [], }] {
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
        PdfTextSaved(data_base64="JVBERi0xLjQK", sig="101:0:101:0:2100", lines=[
          line,
        ]),
        PdfTextPreview(data_base64="JVBERi0xLjQK", lines=[line]),
        PdfTextConflict(current_sig=Some("102:0:102:0:2048")),
        PdfTextConflict(current_sig=None),
        PdfTextRefused(message="missing glyph U+539F"),
      ] : Array[@protocol.EditPdfTextReply]) {
    let decoded : @protocol.EditPdfTextReply = @json.from_json(reply.to_json())
    assert_eq(decoded, reply)
  }
}
