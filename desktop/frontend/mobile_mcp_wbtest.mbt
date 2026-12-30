///|
// language = javascript
extern "js" fn install_mock_mobile_location_bridge(
  reply : String,
) -> () -> Unit =
  #| (reply) => {
  #|   const previous = globalThis.__openseekMobileLocation;
  #|   const calls = [];
  #|   globalThis.__openseekMobileLocation = {
  #|     calls,
  #|     getCurrent(requestJson) {
  #|       calls.push(requestJson);
  #|       return Promise.resolve(reply);
  #|     },
  #|   };
  #|   return () => {
  #|     if (previous === undefined) {
  #|       delete globalThis.__openseekMobileLocation;
  #|     } else {
  #|       globalThis.__openseekMobileLocation = previous;
  #|     }
  #|   };
  #| }

///|
// language = javascript
extern "js" fn last_mock_mobile_location_call() -> String =
  #| () => {
  #|   const calls = globalThis.__openseekMobileLocation?.calls ?? [];
  #|   return calls.length > 0 ? calls[calls.length - 1] : "";
  #| }

///|
async test "mobile MCP dispatcher serves stateless discovery, tools/list, granted coordinates, and permission denials" {
  assert_false(has_mobile_client_tools())
  let ok_payload : Json = {
    "status": "ok",
    "latitude": 31.230416,
    "longitude": 121.473701,
    "coordinate_system": "WGS84",
    "accuracy_meters": 28.5,
    "place": {
      "city": "上海市",
      "district": "黄浦区",
      "formatted_address": "上海市黄浦区人民广场附近",
    },
  }
  let restore = install_mock_mobile_location_bridge(ok_payload.stringify())
  defer restore()
  assert_true(has_mobile_client_tools())
  let web_model = { ..test_model(), is_desktop: false, }
  assert_true(web_model.has_cloud_client_tools())

  let discovered = dispatch_mobile_cloud_mcp("0.2.76", "cloud-1", {
    "jsonrpc": "2.0",
    "id": "d-1",
    "method": "server/discover",
    "params": {
      "_meta": {
        "io.modelcontextprotocol/protocolVersion": "2026-07-28",
        "io.modelcontextprotocol/clientCapabilities": {},
      },
    },
  })
  assert_true(
    discovered
    is {
      "id": "d-1",
      "result": { "supportedVersions": ["2026-07-28"], .. },
      ..
    },
  )

  let listed = dispatch_mobile_cloud_mcp("0.2.76", "cloud-1", {
    "jsonrpc": "2.0",
    "id": "l-1",
    "method": "tools/list",
    "params": {},
  })
  assert_true(
    listed
    is {
      "id": "l-1",
      "result": { "tools": [{ "name": "location_get_current", .. }], .. },
      ..
    },
  )

  let called = dispatch_mobile_cloud_mcp("0.2.76", "cloud-1", {
    "jsonrpc": "2.0",
    "id": "c-1",
    "method": "tools/call",
    "params": {
      "name": "location_get_current",
      "arguments": { "desired_accuracy": "precise" },
    },
  })
  assert_eq(@json.parse(last_mock_mobile_location_call()), {
    "session": "cloud-1",
    "desired_accuracy": "precise",
  })
  guard called
    is {
      "id": "c-1",
      "result": {
        "isError": False,
        "content": [{ "type": "text", "text": String(location_text), .. }],
        ..
      },
      ..
    } else {
    fail("unexpected location reply: \{called.stringify()}")
  }
  assert_eq(@json.parse(location_text), ok_payload)

  let bad_args = dispatch_mobile_cloud_mcp("0.2.76", "cloud-1", {
    "jsonrpc": "2.0",
    "id": "c-2",
    "method": "tools/call",
    "params": {
      "name": "location_get_current",
      "arguments": { "desired_accuracy": "satellite" },
    },
  })
  assert_true(
    bad_args is { "id": "c-2", "result": { "isError": True, .. }, .. },
  )

  let restore_denied = install_mock_mobile_location_bridge(
    (
      {
        "status": "denied",
        "can_open_settings": true,
        "message": "User tapped Don't Allow.",
      } : Json).stringify(),
  )
  defer restore_denied()
  let denied = dispatch_mobile_cloud_mcp("0.2.76", "cloud-1", {
    "jsonrpc": "2.0",
    "id": "c-3",
    "method": "tools/call",
    "params": { "name": "location_get_current", "arguments": {} },
  })
  guard denied
    is {
      "id": "c-3",
      "result": {
        "isError": True,
        "content": [{ "type": "text", "text": String(error_text), .. }],
        ..
      },
      ..
    } else {
    fail("expected denied isError result: \{denied.stringify()}")
  }
  assert_true(error_text.contains("status=denied"))
}
