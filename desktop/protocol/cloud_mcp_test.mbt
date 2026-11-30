///|
test "Cloud MCP requests and events round trip without credentials" {
  let requests : Array[@protocol.CloudMcpRequest] = [
    Dispatch(account="123", session="cloud-a", message={
      "jsonrpc": "2.0",
      "id": 1,
      "method": "tools/list",
    }),
  ]
  for request in requests {
    let json = request.to_json()
    assert_eq((@json.from_json(json) : @protocol.CloudMcpRequest), request)
    assert_false(json.stringify().contains("token"))
  }
  let browser : @protocol.BrowserEventPayload = CloudOpenRequested(
    account="123",
    request="open",
    session="cloud-a",
    url="https://example.test/",
  )
  assert_eq(
    (@json.from_json(browser.to_json()) : @protocol.BrowserEventPayload),
    browser,
  )
}

///|
test "Cloud MCP malformed actions and incomplete routing are rejected" {
  let malformed : Array[Json] = [
    { "account": "123", "action": "unknown" },
    { "account": "123", "action": "dispatch", "message": {} },
    { "action": "questions" },
    { "account": "123", "action": "answer", "answer": null },
  ]
  for json in malformed {
    let failed = try {
      let _ : @protocol.CloudMcpRequest = @json.from_json(json)
      false
    } catch {
      _ => true
    }
    assert_true(failed)
  }
}
