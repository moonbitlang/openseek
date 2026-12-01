///|
test "session message content preserves blocks and accepts legacy strings" {
  let blocks : Json = [
    { "type": "text", "text": "before " },
    {
      "type": "image",
      "media_type": "image/png",
      "data": "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==",
    },
    { "type": "text", "text": " after" },
  ]
  for kind in ["user", "tool_result"] {
    for content in [Json("legacy"), blocks] {
      let record : Json = {
        "kind": kind,
        "payload": {
          "content": content,
          "tool_calls": [],
          "tool_call_id": "call-one",
          "tool_name": "image",
          "is_error": false,
        },
      }
      let item : @protocol.SessionItem = @json.from_json(record)
      match item {
        User(message) =>
          if content == blocks {
            assert_eq(Json(message.content), blocks)
            assert_eq(message.content.text(), "before  after")
            assert_true(message.content.0 is [Text(_), Image(_), Text(_)])
          } else {
            assert_eq(Json(message.content), "legacy")
          }
        ToolResult(result) =>
          if content == blocks {
            assert_eq(Json(result.content), blocks)
            assert_eq(result.content.text(), "before  after")
            assert_true(result.content.0 is [Text(_), Image(_), Text(_)])
          } else {
            assert_eq(Json(result.content), "legacy")
          }
        _ => fail("failed to decode message content")
      }
    }
  }
}

///|
test "invalid content blocks remain unknown records instead of losing parts" {
  let record : Json = {
    "kind": "user",
    "payload": { "content": [{ "type": "file", "file_id": 123 }] },
  }
  let item : @protocol.SessionItem = @json.from_json(record)
  assert_true(item is Unknown(_))
  assert_eq(Json(item), record)
}

///|
test "session images use the shared content decoder and preserve invalid records" {
  for
    image in [
      { "type": "image", "media_type": "image/jpeg", "data": "iVBORw0KGgo=" },
      { "type": "image", "media_type": "image/png", "data": "dGV4dA==" },
    ] {
    let record : Json = { "kind": "user", "payload": { "content": [image] } }
    let item : @protocol.SessionItem = @json.from_json(record)
    assert_true(item is Unknown(_))
    assert_eq(Json(item), record)
  }
}

///|
test "tool result content round-trips image_ref parts and defers inline images" {
  let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg=="
  let inline_blocks : Json = [
    { "type": "text", "text": "before " },
    { "type": "image", "media_type": "image/png", "data": png },
    { "type": "text", "text": " after" },
  ]
  let content : @protocol.SessionContent = @json.from_json(inline_blocks)
  let deferred = content.defer_images()
  assert_eq(deferred.text(), "before  after")
  let encoded = deferred.to_json()
  assert_eq(encoded, [
    { "type": "text", "text": "before " },
    { "type": "image_ref", "media_type": "image/png", "byte_length": 70 },
    { "type": "text", "text": " after" },
  ])
  let decoded : @protocol.SessionContent = @json.from_json(encoded)
  assert_eq(decoded, deferred)
}

///|
test "read session image payload and reply codecs validate required bounds" {
  let payload : @protocol.ReadSessionImagePayload = {
    session: "chat-1",
    workspace: Some("/work"),
    archived: true,
    sequence: 12,
    part_index: 1,
  }
  let wire = payload.to_json()
  assert_eq(wire, {
    "session": "chat-1",
    "workspace": "/work",
    "archived": true,
    "sequence": 12,
    "part_index": 1,
  })
  let decoded : @protocol.ReadSessionImagePayload = @json.from_json(wire)
  assert_eq(decoded, payload)
  let live_minimal : @protocol.ReadSessionImagePayload = @json.from_json({
    "session": "chat-1",
    "sequence": 1,
    "part_index": 0,
  })
  assert_eq(live_minimal, {
    session: "chat-1",
    workspace: None,
    archived: false,
    sequence: 1,
    part_index: 0,
  })
  let reply : @protocol.ReadSessionImageReply = {
    media_type: "image/png",
    data_base64: "iVBORw0KGgo=",
  }
  assert_eq(@json.from_json(reply.to_json()), reply)
}
