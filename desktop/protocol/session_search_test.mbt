///|
test "session search codecs round trip title and body results and reject invalid requests" {
  let request : @protocol.SessionSearchPayload = {
    query: "中文",
    include_archived: true,
    generation: Some(7),
    limit: Some(50),
    include_titles: Some(false),
  }
  let decoded : @protocol.SessionSearchPayload = @json.from_json(
    request.to_json(),
  )
  assert_eq(decoded, request)
  let legacy_request : @protocol.SessionSearchPayload = @json.from_json({
    "query": "title",
    "include_archived": false,
  })
  assert_eq(legacy_request, {
    query: "title",
    include_archived: false,
    generation: None,
    limit: None,
    include_titles: None,
  })
  let cancel : @protocol.CancelSessionSearchPayload = { generation: 7, }
  let decoded_cancel : @protocol.CancelSessionSearchPayload = @json.from_json(
    cancel.to_json(),
  )
  assert_eq(decoded_cancel, cancel)
  let reply : @protocol.SessionSearchReply = {
    hits: [
      {
        session: "s",
        workspace: "/project",
        title: "Release notes",
        archived: false,
        updated_at_ms: None,
        title_matched: false,
        excerpt: Some({
          text: "Use the ceramic gasket.",
          role: Assistant,
          match_start: 8,
          match_end: 22,
        }),
      },
    ],
    errors: ["unreadable store"],
    has_more: true,
    generation: 7,
    cancelled: false,
    body_error: Some({
      code: "rg_unavailable",
      message: "cli/rg could not start",
    }),
  }
  let decoded : @protocol.SessionSearchReply = @json.from_json(reply.to_json())
  assert_eq(decoded, reply)
  let legacy_reply : @protocol.SessionSearchReply = @json.from_json({
    "hits": [
      {
        "session": "s",
        "workspace": "/project",
        "title": "Title",
        "archived": false,
      },
    ],
    "errors": [],
    "has_more": false,
  })
  assert_eq(legacy_reply, {
    hits: [
      {
        session: "s",
        workspace: "/project",
        title: "Title",
        archived: false,
        updated_at_ms: None,
        title_matched: true,
        excerpt: None,
      },
    ],
    errors: [],
    has_more: false,
    generation: 0,
    cancelled: false,
    body_error: None,
  })
  let invalid : Array[Json] = [
    { "include_archived": false },
    { "query": "text", "include_archived": "yes" },
    { "query": null, "include_archived": false },
    { "query": "text", "include_archived": false, "generation": "bad" },
    { "query": "text", "include_archived": false, "include_titles": "no" },
  ]
  for json in invalid {
    try (@json.from_json(json) : @protocol.SessionSearchPayload) catch {
      _ => ()
    } noraise {
      _ => fail("accepted malformed request")
    }
  }
}
