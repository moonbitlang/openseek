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
    is_serif: true,
    is_monospace: false,
    is_bold: true,
    is_italic: false,
    text_color: "#1e3a8a",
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
    is_serif: false,
    is_monospace: true,
    is_bold: false,
    is_italic: false,
    text_color: "#e2e8f0",
  }
  let line : @protocol.PdfEditableLine = {
    page: 1,
    line_id: "p1:s0:o3-3:l0",
    line_ids: ["p1:s0:o3-3:l0", "p1:s0:o5-5:l1"],
    expected_line_texts: ["OpenSeek PDF", "preview"],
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
    font_size_user: 20.0,
    font_weight: 700,
    font_family: "STSongti-SC-Bold",
    is_serif: true,
    is_monospace: false,
    is_bold: true,
    is_italic: false,
    text_color: "#1e3a8a",
    spans: [span0, span1],
    is_multiline_paragraph: true,
    wrap_width_user: 214.52,
    line_leading_user: 24.0,
    first_line_indent_user: 0.0,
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
    line_id: "p1:s0:o3-3:l0",
    line_ids: ["p1:s0:o3-3:l0", "p1:s0:o5-5:l1"],
    expected_text: "OpenSeek PDF preview",
    expected_line_texts: ["OpenSeek PDF", "preview"],
    replacement_text: "OpenSeek PDF edited",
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
  fields.remove("replacement_text")
  let missing : @protocol.PdfWriteRequest? = Some(
    @json.from_json(Json::object(fields)),
  ) catch {
    _ => None
  }
  assert_true(missing is None)
  fields["replacement_text"] = ""
  let deletion : @protocol.PdfWriteRequest = @json.from_json(
    Json::object(fields),
  )
  assert_eq(deletion, ReplaceText({ ..edit_req, replacement_text: "", }))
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

///|
test "PdfEditableLine decoder rejects inverted bounding boxes and fills minimal defaults" {
  let bad_box : @protocol.PdfEditableLine? = Some(
    @json.from_json({
      "page": 1,
      "line_id": "p1:s0:o3-3:l0",
      "min_x": 100.0,
      "min_y": 10.0,
      "max_x": 50.0,
      "max_y": 20.0,
      "text": "Bad",
      "font_size_user": 12.0,
      "editable": true,
    }),
  ) catch {
    _ => None
  }
  assert_true(bad_box is None)
  let bad_page : @protocol.EditPdfTextPayload? = Some(
    @json.from_json({
      "path": "/workspace/a.pdf",
      "expected_sig": "1:0:1:0:10",
      "page": 0,
      "line_id": "p0",
      "expected_text": "a",
      "replacement_text": "b",
    }),
  ) catch {
    _ => None
  }
  assert_true(bad_page is None)
  let minimal_line : @protocol.PdfEditableLine = @json.from_json({
    "page": 1,
    "line_id": "p1:s0:o3-3:l0",
    "min_x": 72.0,
    "min_y": 700.0,
    "max_x": 200.0,
    "max_y": 720.0,
    "text": "Minimal",
    "font_size_user": 16.0,
    "editable": true,
  })
  assert_eq(minimal_line.baseline_x, 72.0)
  assert_eq(minimal_line.baseline_y, 704.0)
  assert_eq(minimal_line.trimmed_min_x, 72.0)
  assert_eq(minimal_line.font_weight, 400)
  assert_eq(minimal_line.line_ids, ["p1:s0:o3-3:l0"])
  assert_eq(minimal_line.expected_line_texts, ["Minimal"])
  assert_false(minimal_line.is_multiline_paragraph)
  assert_eq(minimal_line.text_color, "#000000")
  let pattern_line : @protocol.PdfEditableLine = @json.from_json({
    "page": 1,
    "line_id": "p1:s0:o7-7:l0",
    "min_x": 72.0,
    "min_y": 660.0,
    "max_x": 200.0,
    "max_y": 680.0,
    "text": "Pattern fill",
    "font_size_user": 16.0,
    "text_color": "",
    "editable": true,
  })
  assert_eq(pattern_line.text_color, "")
  let roundtrip_pattern : @protocol.PdfEditableLine = @json.from_json(
    pattern_line.to_json(),
  )
  assert_eq(roundtrip_pattern, pattern_line)
}
