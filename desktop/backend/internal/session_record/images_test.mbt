///|
async test "read_document defers tool_result images and read_image resolves them" {
  let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg=="
  let session = "chat-1"
  let (root, path) = record_fixture(session)
  let user_line =
    #|{"sequence":1,"ts":1000,"item":{"kind":"user","payload":{"content":[{"type":"text","text":"look"},{"type":"image","media_type":"image/png","data":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg=="}]}}}
    #|
  let tool_line =
    #|{"sequence":2,"ts":2000,"item":{"kind":"tool_result","payload":{"tool_call_id":"call-1","tool_name":"read_image","is_error":false,"content":[{"type":"text","text":"Image: a.png"},{"type":"image","media_type":"image/png","data":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg=="}]}}}
    #|
  write_record(path, header_line(session) + user_line + tool_line)
  // Deferred read replaces tool_result images with ImageRef while keeping
  // user images inline.
  let deferred = @session_record.read_document(root, session, defer_images=true)
  let events = deferred.events.unwrap_or([])
  assert_eq(events.length(), 2)
  assert_true(
    events[0].item is User({ content: Content([Text(_), Image(_)]), .. }),
  )
  assert_true(
    events[1].item
    is ToolResult(
      {
        content: SessionContent(
          [
            Text("Image: a.png"),
            ImageRef(media_type="image/png", byte_length=70),
          ],
        ),
        ..
      },
    ),
  )
  // Full read still returns inline images.
  let full = @session_record.read_document(root, session)
  let full_events = full.events.unwrap_or([])
  assert_true(
    full_events[1].item
    is ToolResult(
      { content: SessionContent([Text("Image: a.png"), Image(_)]), .. },
    ),
  )
  // On-demand read resolves the exact image part verbatim.
  let resolved = @session_record.read_image(
    root,
    session,
    sequence=2,
    part_index=1,
  )
  assert_eq(resolved, { media_type: "image/png", data_base64: png, })
}
