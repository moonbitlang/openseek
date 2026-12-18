///|
test "PDF text inspect and edit protocol payloads and replies round-trip JSON" {
  let inspect_req : @protocol.InspectPdfTextPayload = {
    path: "/workspace/docs/report.pdf",
  }
  let decoded_inspect : @protocol.InspectPdfTextPayload = @json.from_json(
    inspect_req.to_json(),
  )
  assert_eq(decoded_inspect, inspect_req)
  let line : @protocol.PdfEditableLine = {
    page: 1,
    line_id: "p1:s0:o3-3:l0",
    min_x: 72.0,
    min_y: 705.5,
    max_x: 286.52,
    max_y: 728.62,
    baseline_x: 72.0,
    baseline_y: 710.0,
    text: "OpenSeek PDF preview",
    font_size_user: 20.0,
    font_family: "STSongti-SC-Bold",
    is_serif: true,
    is_monospace: false,
    is_bold: true,
    is_italic: false,
    text_color: "#1e3a8a",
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
    expected_text: "OpenSeek PDF preview",
    replacement_text: "OpenSeek PDF edited",
  }
  let decoded_edit : @protocol.EditPdfTextPayload = @json.from_json(
    edit_req.to_json(),
  )
  assert_eq(decoded_edit, edit_req)
  for
    reply in (
      [
        PdfTextSaved(data_base64="JVBERi0xLjQK", sig="101:0:101:0:2100", lines=[
          line,
        ]),
        PdfTextConflict(current_sig="102:0:102:0:2048"),
        PdfTextRefused(message="missing glyph U+539F"),
      ] : Array[@protocol.EditPdfTextReply]) {
    let decoded : @protocol.EditPdfTextReply = @json.from_json(reply.to_json())
    assert_eq(decoded, reply)
  }
}

///|
test "PdfEditableLine decoder rejects inverted bounding boxes and invalid pages" {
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
  assert_eq(minimal_line.font_family, "")
  assert_false(minimal_line.is_serif)
  assert_false(minimal_line.is_monospace)
  assert_false(minimal_line.is_bold)
  assert_false(minimal_line.is_italic)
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
