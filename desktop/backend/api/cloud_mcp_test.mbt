///|
async test "Cloud MCP discovers only client tools without loading Local history" {
  let dir : @pathx.Path = Path(@fs.tmpdir(prefix="seekmoon-cloud-mcp-"))
  defer @fs.remove(dir.to_string(), recursive=true)
  let store = signed_in_store(dir)
  let opened : Array[String] = []
  let state = @api.ApiState(engine="must-not-launch", auth=store, cloud_browser=_ => {
    name: "browser_open",
    description: "Test browser",
    input_schema: Json::empty_object(),
    call: call => {
      opened.push(call.session)
      [Text("opened")]
    },
  })
  let catalog = @api.endpoints(state, HostConnection())
  guard catalog.iter().find_first(endpoint => endpoint.name() == "cloud.mcp")
    is Some(endpoint) else {
    fail("missing Cloud MCP endpoint")
  }
  async fn dispatch(session : String, method_ : String, params : Json) -> Json {
    endpoint.invoke(
      @protocol.CloudMcpRequest::Dispatch(account="123", session~, message={
        "jsonrpc": "2.0",
        "id": 1,
        "method": Json(method_),
        "params": params,
      }).to_json(),
    )
  }
  assert_true(
    dispatch("cloud-a", "initialize", {})
    is { "result": { "serverInfo": { "name": "seekmoon", .. }, .. }, .. },
  )
  assert_true(
    dispatch("cloud-a", "tools/list", {})
    is {
      "result": {
        "tools": [
          { "name": "browser_open", .. },
          { "name": "preview_open", .. },
        ],
        ..
      },
      ..
    },
  )
  let _ = dispatch("cloud-b", "tools/call", {
    "name": "browser_open",
    "arguments": { "url": "https://example.test/" },
  })
  assert_eq(opened, ["cloud-b"])
  let previews : @async.Queue[@protocol.PreviewOpenRequest] = Queue(
    kind=Blocking(8),
  )
  let preview_subscription = state.subscribe(
    previews,
    map=event => {
      match event {
        PreviewOpen(request) => Some(request)
        _ => None
      }
    },
    on_lag=sub => sub.close(),
  )
  defer preview_subscription.close()
  for
    path in [
      "index.html", "report.pdf", "image.png", "report.docx", "src/main.mbt", "notes.txt",
    ] {
    let result = dispatch("cloud-b", "tools/call", {
      "name": "preview_open",
      "arguments": {
        "path": Json(path),
        "session": "wrong-session",
        "workspace": "/wrong-workspace",
      },
    })
    guard result
      is {
        "result": {
          "isError": false,
          "content": [{ "text": String(text), .. }],
          ..
        },
        ..
      } else {
      fail("preview request was not accepted")
    }
    assert_true(@json.parse(text) is { "status": "opening", .. })
    assert_eq(
      previews.try_get(),
      Some(Cloud(account="123", session="cloud-b", path~)),
    )
  }

  assert_true(
    dispatch("cloud-a", "tools/call", { "name": "browser_navigate" })
    is { "error": { "code": -32602, .. }, .. },
  )
  let questions : @protocol.UserQuestionSnapshot = @json.from_json(
    invoke_shared(state, "user_questions.list", {}),
  )
  assert_true(questions.requests.is_empty())
  async fn expect_rejected(account : String) -> Unit {
    let request : @protocol.CloudMcpRequest = Dispatch(
      account~,
      session="cloud-a",
      message={},
    )
    try endpoint.invoke(request.to_json()) catch {
      @host.HostError(_) => ()
      error => raise error
    } noraise {
      _ => fail("Cloud MCP accepted a signed-out account")
    }
  }
  expect_rejected("other")
  // Retiring the native account also fences the already-created dispatcher.
  store.expire_account("ts_current")
  expect_rejected("123")
}
