///|
/// True when `decode` refuses its input. Every rejection assertion below is
/// this shape; only the payload type and the JSON literal differ, so the
/// try/catch/noraise scaffold lives here once.
fn refused(decode : () -> Unit raise) -> Bool {
  try decode() catch {
    _ => true
  } noraise {
    _ => false
  }
}

///|
test "unknown session items preserve their complete wire object" {
  let raw : Json = {
    "kind": "future_item",
    "payload": { "value": 42 },
    "future_field": true,
  }
  let item : @protocol.SessionItem = @json.from_json(raw)
  guard item is Unknown(preserved) else {
    fail("expected an unknown session item")
  }
  @debug.assert_eq(preserved, raw)
  @debug.assert_eq(item.to_json(), raw)
}

///|
test "a durable prompt keeps its text whatever the submission tag looks like" {
  // An absent submission tag is omitted rather than encoded as null.
  let untagged : @protocol.SessionUserMessage = {
    content: Content([Text("hello")]),
    submission_id: None,
  }
  @debug.assert_eq(untagged.to_json(), { "content": "hello" })
  let tagged : @protocol.SessionUserMessage = {
    content: Content([Text("hello")]),
    submission_id: Some("sub-1"),
  }
  @debug.assert_eq(tagged.to_json(), {
    "content": "hello",
    "submission_id": "sub-1",
  })

  // The tag is a correlation hint. Every way of not having one decodes to the
  // same untagged prompt, and the text survives all of them — a refusal here
  // would reach `SessionItem` as `Unknown` and drop the prompt off screen.
  for
    absent in (
      [
        { "content": "hello" },
        { "content": "hello", "submission_id": null },
        { "content": "hello", "submission_id": 7 },
        { "content": "hello", "annotated_by_a_newer_store": true },
      ] : Array[Json]) {
    let decoded : @protocol.SessionUserMessage = @json.from_json(absent)
    assert_eq(decoded.content.text(), "hello")
    assert_eq(decoded.submission_id, None)
  }
  let carried : @protocol.SessionUserMessage = @json.from_json({
    "content": "hello",
    "submission_id": "sub-1",
  })
  assert_eq(carried.submission_id, Some("sub-1"))

  // The message itself is required, and refusing is what makes the enclosing
  // item keep the raw line instead of inventing an empty prompt.
  let contentless : Json = {
    "kind": "user",
    "payload": { "submission_id": "s" },
  }
  let item : @protocol.SessionItem = @json.from_json(contentless)
  assert_true(item is Unknown(_))
}

///|
test "durable assistant replay provenance has an explicit codec" {
  let plain : @protocol.SessionAssistantMessage = {
    content: "answer",
    tool_calls: None,
    reasoning_content: None,
    is_replay: None,
  }
  @debug.assert_eq(plain.to_json(), { "content": "answer" })
  let replay : @protocol.SessionAssistantMessage = {
    content: "answer",
    tool_calls: Some([]),
    reasoning_content: Some("thought"),
    is_replay: Some(true),
  }
  @debug.assert_eq(replay.to_json(), {
    "content": "answer",
    "tool_calls": [],
    "reasoning_content": "thought",
    "is_replay": true,
  })
  let decoded : @protocol.SessionAssistantMessage = @json.from_json(
    replay.to_json(),
  )
  assert_eq(decoded, replay)

  // Optional annotations cannot hide otherwise readable prose.
  let tolerant : @protocol.SessionAssistantMessage = @json.from_json({
    "content": "answer",
    "reasoning_content": 7,
    "is_replay": "yes",
    "newer_annotation": true,
  })
  assert_eq(tolerant.reasoning_content, None)
  assert_eq(tolerant.is_replay, None)

  // Content and a present tool-call list are functional data. Invalid values
  // make the enclosing item preserve the complete raw event as Unknown.
  for
    payload in (
      [
        { "tool_calls": [] },
        { "content": null, "tool_calls": [] },
        { "content": "answer", "tool_calls": "lost" },
      ] : Array[Json]) {
    let item : @protocol.SessionItem = @json.from_json({
      "kind": "assistant",
      "payload": payload,
    })
    assert_true(item is Unknown(_))
  }
}

///|
test "durable tool results explicitly encode their optional brief" {
  let plain : @protocol.SessionToolResult = {
    data: None,
    tool_call_id: "call-1",
    tool_name: "read",
    content: Content([Text("contents")]),
    is_error: false,
    brief: None,
  }
  @debug.assert_eq(plain.to_json(), {
    "tool_call_id": "call-1",
    "tool_name": "read",
    "content": "contents",
    "is_error": false,
  })
  let annotated : @protocol.SessionToolResult = {
    ..plain,
    brief: Some("read moon.mod"),
  }
  @debug.assert_eq(annotated.to_json(), {
    "tool_call_id": "call-1",
    "tool_name": "read",
    "content": "contents",
    "is_error": false,
    "brief": "read moon.mod",
  })
}

///|
test "durable tool result data round-trips and null reads as absent" {
  let structured : @protocol.SessionToolResult = {
    data: Some({ "sources": [{ "url": "https://example.com" }] }),
    tool_call_id: "call-2",
    tool_name: "web_search",
    content: Content([Text("Sources:")]),
    is_error: false,
    brief: None,
  }
  let encoded = structured.to_json()
  @debug.assert_eq(encoded, {
    "tool_call_id": "call-2",
    "tool_name": "web_search",
    "content": "Sources:",
    "is_error": false,
    "data": { "sources": [{ "url": "https://example.com" }] },
  })
  let decoded : @protocol.SessionToolResult = @json.from_json(encoded)
  assert_eq(decoded, structured)
  // Absent and explicit null both decode to None, and neither is re-emitted.
  for
    wire in [
      (
        {
          "tool_call_id": "c",
          "tool_name": "t",
          "content": "",
          "is_error": false,
        } : Json),
      {
        "tool_call_id": "c",
        "tool_name": "t",
        "content": "",
        "is_error": false,
        "data": null,
      },
    ] {
    let decoded : @protocol.SessionToolResult = @json.from_json(wire)
    assert_true(decoded.data is None)
    assert_false(decoded.to_json() is { "data": _, .. })
  }
}

///|
test "durable tool result brief cannot hide a valid result" {
  for
    payload in (
      [
        {
          "tool_call_id": "call-1",
          "tool_name": "read",
          "content": "contents",
          "is_error": false,
        },
        {
          "tool_call_id": "call-1",
          "tool_name": "read",
          "content": "contents",
          "is_error": false,
          "brief": null,
        },
        {
          "tool_call_id": "call-1",
          "tool_name": "read",
          "content": "contents",
          "is_error": false,
          "brief": 7,
        },
        {
          "tool_call_id": "call-1",
          "tool_name": "read",
          "content": "contents",
          "is_error": false,
          "future_annotation": true,
        },
      ] : Array[Json]) {
    let decoded : @protocol.SessionToolResult = @json.from_json(payload)
    assert_eq(decoded.brief, None)
  }
  let annotated : @protocol.SessionToolResult = @json.from_json({
    "tool_call_id": "call-1",
    "tool_name": "read",
    "content": "contents",
    "is_error": false,
    "brief": "read moon.mod",
  })
  assert_eq(annotated.brief, Some("read moon.mod"))

  // Every core field is required and typed; `SessionItem` preserves any
  // invalid record verbatim instead of inventing a partial tool result.
  for
    payload in (
      [
        { "tool_name": "read", "content": "contents", "is_error": false },
        {
          "tool_call_id": null,
          "tool_name": "read",
          "content": "contents",
          "is_error": false,
        },
        {
          "tool_call_id": "call-1",
          "tool_name": 7,
          "content": "contents",
          "is_error": false,
        },
        {
          "tool_call_id": "call-1",
          "tool_name": "read",
          "content": false,
          "is_error": false,
        },
        {
          "tool_call_id": "call-1",
          "tool_name": "read",
          "content": "contents",
          "is_error": "no",
        },
      ] : Array[Json]) {
    let item : @protocol.SessionItem = @json.from_json({
      "kind": "tool_result",
      "payload": payload,
    })
    assert_true(item is Unknown(_))
  }
}

///|
test "agent connected carries the host protocol revision and always decodes" {
  guard @protocol.Notification::from_wire("agent.connected", {
      "protocol": 3,
      "roots": ["/work"],
    })
    is Some(AgentConnected(current)) else {
    fail("a current connect did not decode")
  }
  assert_eq(current.protocol, Some(3))
  // Earlier hosts and malformed revisions still connect, with no revision a
  // client could accept, so the page can report them instead of waiting.
  let earlier_hosts : Array[Json] = [
    { "stage": "serving" },
    { "stage": "draining" },
    { "ready": true },
    {},
    { "protocol": "1" },
    { "protocol": 1.5 },
    { "protocol": null },
    Json::null(),
  ]
  for params in earlier_hosts {
    guard @protocol.Notification::from_wire("agent.connected", params)
      is Some(AgentConnected(earlier)) else {
      fail("an earlier host's connect was dropped: \{params.stringify()}")
    }
    assert_eq(earlier.protocol, None)
  }
  @debug.assert_eq(
    (
      { protocol: Some(@protocol.HostProtocolRevision), } :
      @protocol.ConnectedPayload).to_json(),
    { "protocol": Json(@protocol.HostProtocolRevision) },
  )
  @debug.assert_eq(
    ({ protocol: None, } : @protocol.ConnectedPayload).to_json(),
    Json::object({}),
  )
}

///|
test "new payload shapes fall back to a raw session item" {
  let raw : Json = {
    "kind": "terminal",
    "payload": { "kind": "future_terminal", "message": "later" },
  }
  let item : @protocol.SessionItem = @json.from_json(raw)
  guard item is UnknownTerminal(preserved) else {
    fail("expected a future terminal boundary to remain raw")
  }
  @debug.assert_eq(preserved, raw)
  @debug.assert_eq(item.to_json(), raw)
  let missing_payload : Json = { "kind": "terminal", "future_field": true }
  let missing_item : @protocol.SessionItem = @json.from_json(missing_payload)
  guard missing_item is UnknownTerminal(preserved) else {
    fail("expected a malformed terminal boundary to remain raw")
  }
  @debug.assert_eq(preserved, missing_payload)
}

///|
test "Git original-file replies round-trip through their manual codec" {
  let replies : Array[@protocol.GitOriginalFileReply] = [
    Missing,
    BinaryOriginal,
    OversizedOriginal,
    OriginalContent("fn main { println(\"hi\") }"),
  ]
  for reply in replies {
    let decoded : @protocol.GitOriginalFileReply = @json.from_json(
      reply.to_json(),
    )
    @debug.assert_eq(decoded, reply)
  }
}

///|
test "file reads use one absolute path and may return image bytes" {
  let request : @protocol.ReadFilePayload = @json.from_json({
    "path": "/work/readme.md",
  })
  assert_eq(request.path, "/work/readme.md")
  assert_eq(request.root, None)
  @debug.assert_eq(request.to_json(), { "path": "/work/readme.md" })
  let relative : @protocol.ReadFilePayload = {
    max_bytes: None,
    path: "../image.png",
    root: Some("/work/project"),
  }
  @debug.assert_eq(relative.to_json(), {
    "path": "../image.png",
    "root": "/work/project",
  })
  let reply = @protocol.BinaryContent(
    data_base64="iVBORw0KGgo=",
    media_type="image/png",
    sig="12:34",
  )
  let decoded : @protocol.ReadFileReply = @json.from_json(reply.to_json())
  @debug.assert_eq(decoded, reply)
}

///|
test "open-path replies distinguish system, editor, browser, and directory targets" {
  let legacy : @protocol.OpenPathReply = @json.from_json({ "opened": true })
  @debug.assert_eq(legacy, Opened)
  let system : @protocol.OpenPathReply = Opened
  let ordinary : @protocol.OpenPathReply = Editor({
    path: "/work/README.md",
    line: None,
    column: None,
  })
  let positioned : @protocol.OpenPathReply = Editor({
    path: "/work/src/main.mbt",
    line: Some(2738),
    column: Some(17),
  })
  let directory : @protocol.OpenPathReply = Directory({ path: "src", })
  let browser : @protocol.OpenPathReply = Browser("/work/index.html")
  @debug.assert_eq(browser.to_json(), {
    "opened": false,
    "browser_target": { "path": "/work/index.html" },
  })
  let refusal : @protocol.OpenPathReply = Refused(
    "File does not exist: nope.mbt",
  )
  for
    reply in [
      system,
      ordinary,
      positioned,
      directory,
      browser,
      Browser("/tmp/中文 #100%.pdf"),
      refusal,
    ] {
    let decoded : @protocol.OpenPathReply = @json.from_json(reply.to_json())
    @debug.assert_eq(decoded, reply)
  }
  let invalid_targets : Array[Json] = [
    null,
    {},
    { "path": null },
    { "path": 42 },
    { "path": "relative.html" },
    { "path": "//remote/index.html" },
  ]
  for target in invalid_targets {
    assert_true(
      refused(() => {
        let _ : @protocol.OpenPathReply = @json.from_json({
          "opened": false,
          "browser_target": target,
        })
      }),
    )
  }
}

///|
test "reveal-path replies preserve success and refusal" {
  let replies : Array[@protocol.RevealPathReply] = [
    Revealed,
    RevealRefused("File does not exist: missing.mbt"),
  ]
  for reply in replies {
    let decoded : @protocol.RevealPathReply = @json.from_json(reply.to_json())
    @debug.assert_eq(decoded, reply)
  }
}

///|
test "archive replies keep success compatible and encode dirty confirmation" {
  let sessions : @protocol.SessionsReply = { groups: [], }
  let success = @protocol.ArchiveReply::Archived(sessions)
  @debug.assert_eq(success.to_json(), sessions.to_json())
  let decoded_success : @protocol.ArchiveReply = @json.from_json(
    sessions.to_json(),
  )
  @debug.assert_eq(decoded_success, success)
  let refusal : @protocol.ArchiveReply = NeedsForce({
    worktree: "wt-1",
    dirty_paths: ["desktop/lepus", "editor/tokenizer.mbt"],
    dirty_path_count: 5,
  })
  let decoded_refusal : @protocol.ArchiveReply = @json.from_json(
    refusal.to_json(),
  )
  @debug.assert_eq(decoded_refusal, refusal)
}

///|
test "delete replies and payloads round-trip with optional fields absent" {
  let checkout : @protocol.CheckoutRemoval = {
    worktree: "wt-1",
    dirty_paths: ["notes.txt"],
    dirty_path_count: 3,
  }
  let deleted : @protocol.SessionDeleteReply = Deleted
  @debug.assert_eq(deleted.to_json(), { "kind": "deleted" })
  let decoded : @protocol.SessionDeleteReply = @json.from_json(
    deleted.to_json(),
  )
  @debug.assert_eq(decoded, deleted)
  let refusal : @protocol.SessionDeleteReply = Unconfirmed(checkout)
  let decoded : @protocol.SessionDeleteReply = @json.from_json(
    refusal.to_json(),
  )
  @debug.assert_eq(decoded, refusal)
  // A reply without a kind is not a committed delete.
  try {
    let _ : @protocol.SessionDeleteReply = @json.from_json({ "groups": [] })
  } catch {
    _ => ()
  } noraise {
    _ => fail("a delete reply without a kind decoded")
  }
  // No checkout is an absent field, not an empty worktree name.
  let nothing : @protocol.SessionDeleteCheckReply = { checkout: None, }
  @debug.assert_eq(nothing.to_json(), {})
  let decoded : @protocol.SessionDeleteCheckReply = @json.from_json({})
  @debug.assert_eq(decoded, nothing)
  let found : @protocol.SessionDeleteCheckReply = { checkout: Some(checkout), }
  let decoded : @protocol.SessionDeleteCheckReply = @json.from_json(
    found.to_json(),
  )
  @debug.assert_eq(decoded, found)
  let check : @protocol.SessionDeleteCheckPayload = {
    session: "chat",
    workspace: "/work/project",
  }
  let decoded : @protocol.SessionDeleteCheckPayload = @json.from_json(
    check.to_json(),
  )
  @debug.assert_eq(decoded, check)
  let plain : @protocol.SessionDeletePayload = @json.from_json({
    "session": "chat",
    "workspace": "/work/project",
  })
  assert_eq(plain.worktree, None)
  assert_eq(plain.force, None)
  @debug.assert_eq(plain.to_json(), {
    "session": "chat",
    "workspace": "/work/project",
  })
  let forced : @protocol.SessionDeletePayload = {
    session: "chat",
    workspace: "/work/project",
    worktree: Some("wt-1"),
    force: Some(true),
  }
  let decoded : @protocol.SessionDeletePayload = @json.from_json(
    forced.to_json(),
  )
  @debug.assert_eq(decoded, forced)
}

///|
test "worktree creation requires workspace and session" {
  let payload : @protocol.WorktreeCreatePayload = @json.from_json({
    "workspace": "/work/project",
    "session": "session-1",
    "futureMetadata": true,
  })
  assert_eq(payload.workspace, "/work/project")
  assert_eq(payload.session, "session-1")
  @debug.assert_eq(payload.to_json(), {
    "workspace": "/work/project",
    "session": "session-1",
  })
  let missing_rejected = refused(() => {
    let _ : @protocol.WorktreeCreatePayload = @json.from_json({
      "workspace": "/work/project",
    })
  })
  assert_true(missing_rejected)
  let wrong_type_rejected = refused(() => {
    let _ : @protocol.WorktreeCreatePayload = @json.from_json({
      "workspace": "/work/project",
      "session": 7,
    })
  })
  assert_true(wrong_type_rejected)
}

///|
test "Git changes replies preserve review identities and accept legacy omission" {
  let reply : @protocol.GitChangesReply = {
    repository: true,
    head: Some("0123456789abcdef"),
    baseline: Some("fedcba9876543210"),
    changes: [],
  }
  let decoded : @protocol.GitChangesReply = @json.from_json(reply.to_json())
  @debug.assert_eq(decoded, reply)
  let legacy : @protocol.GitChangesReply = @json.from_json({
    "repository": true,
    "changes": [],
  })
  @debug.assert_eq(legacy.head, None)
  @debug.assert_eq(legacy.baseline, None)
}

///|
test "Git original-file payloads pin a revision and accept legacy omission" {
  let payload : @protocol.GitOriginalFilePayload = {
    session: "session",
    workspace: Some("/worktree"),
    path: "src/main.mbt",
    revision: Some("0123456789abcdef"),
  }
  let decoded : @protocol.GitOriginalFilePayload = @json.from_json(
    payload.to_json(),
  )
  @debug.assert_eq(decoded, payload)
  let legacy : @protocol.GitOriginalFilePayload = @json.from_json({
    "session": "session",
    "workspace": "/worktree",
    "path": "src/main.mbt",
  })
  @debug.assert_eq(legacy.revision, None)
}

///|
test "file search payload and reply round-trip at the JSON boundary" {
  let raw_payload : Json = {
    "path": "/work/project",
    "cache_key": "quick-open:session-1:7",
    "query": "src main",
    "max_results": 512,
    "generation": 7,
  }
  let payload : @protocol.SearchFilesPayload = @json.from_json(raw_payload)
  assert_eq(payload.path, "/work/project")
  assert_eq(payload.cache_key, "quick-open:session-1:7")
  assert_eq(payload.query, "src main")
  assert_eq(payload.max_results, 512)
  assert_eq(payload.generation, 7)
  @debug.assert_eq(payload.to_json(), raw_payload)
  let raw_reply : Json = {
    "files": ["src/main.mbt", "src/main_test.mbt"],
    "from_cache": true,
    "limit_hit": false,
    "cancelled": false,
  }
  let reply : @protocol.SearchFilesReply = @json.from_json(raw_reply)
  assert_eq(reply.files, ["src/main.mbt", "src/main_test.mbt"])
  assert_true(reply.from_cache)
  assert_false(reply.limit_hit)
  assert_false(reply.cancelled)
  @debug.assert_eq(reply.to_json(), raw_reply)
  let raw_cancel : Json = {
    "cache_key": "quick-open:session-1:7",
    "generation": 7,
  }
  let cancel : @protocol.CancelSearchFilesPayload = @json.from_json(raw_cancel)
  assert_eq(cancel.cache_key, "quick-open:session-1:7")
  assert_eq(cancel.generation, 7)
  @debug.assert_eq(cancel.to_json(), raw_cancel)
  let raw_clear : Json = { "cache_key": "quick-open:session-1:7" }
  let clear : @protocol.ClearFileSearchCachePayload = @json.from_json(raw_clear)
  assert_eq(clear.cache_key, "quick-open:session-1:7")
  @debug.assert_eq(clear.to_json(), raw_clear)
}

///|
test "text search payload and UTF-16 reply round-trip at the JSON boundary" {
  let raw_payload : Json = {
    "root": "/work/project",
    "query": "moon",
    "regex": false,
    "case_sensitive": true,
    "whole_word": true,
    "include_glob": "src/**,tests/**",
    "exclude_glob": "**/*.snap",
    "session_key": "search:session-1:/work/project",
    "generation": 9,
    "max_results": 20000,
  }
  let payload : @protocol.SearchTextPayload = @json.from_json(raw_payload)
  assert_eq(payload.root, "/work/project")
  assert_eq(payload.query, "moon")
  assert_false(payload.regex)
  assert_true(payload.case_sensitive)
  assert_true(payload.whole_word)
  assert_eq(payload.include_glob, "src/**,tests/**")
  assert_eq(payload.exclude_glob, "**/*.snap")
  assert_eq(payload.session_key, "search:session-1:/work/project")
  assert_eq(payload.generation, 9)
  assert_eq(payload.max_results, 20000)
  @debug.assert_eq(payload.to_json(), raw_payload)
  let raw_reply : Json = {
    "root": "/work/project",
    "generation": 9,
    "matches": [
      {
        "path": "src/main.mbt",
        "line_number": 4,
        "preview": "let moon = \"🌙\"",
        "preview_start_column": 1,
        "ranges": [{ "start_column": 5, "end_column": 9 }],
      },
    ],
    "match_count": 1,
    "file_count": 1,
    "limit_hit": false,
    "cancelled": false,
  }
  let reply : @protocol.SearchTextReply = @json.from_json(raw_reply)
  assert_eq(reply.matches[0].ranges[0].start_column, 5)
  assert_eq(reply.matches[0].ranges[0].end_column, 9)
  assert_true(reply.error is None)
  @debug.assert_eq(reply.to_json(), raw_reply)
  let cancel : @protocol.CancelSearchTextPayload = {
    session_key: "search:session-1:/work/project",
    generation: 9,
  }
  let decoded : @protocol.CancelSearchTextPayload = @json.from_json(
    cancel.to_json(),
  )
  @debug.assert_eq(decoded, cancel)
  let raw_error_reply : Json = {
    "root": "/work/project",
    "generation": 10,
    "matches": [],
    "match_count": 0,
    "file_count": 0,
    "limit_hit": false,
    "cancelled": false,
    "error_code": "invalid_regex",
    "error_message": "regex parse error",
  }
  let error_reply : @protocol.SearchTextReply = @json.from_json(raw_error_reply)
  assert_eq(
    error_reply.error,
    Some({ code: "invalid_regex", message: "regex parse error", }),
  )
  @debug.assert_eq(error_reply.to_json(), raw_error_reply)
}

///|
test "text search payload rejects missing and invalid required fields" {
  let missing_rejected = refused(() => {
    let _ : @protocol.SearchTextPayload = @json.from_json({
      "root": "/work/project",
      "query": "moon",
      "regex": false,
      "case_sensitive": false,
      "whole_word": false,
      "include_glob": "",
      "exclude_glob": "",
      "generation": 1,
      "max_results": 20000,
    })
  })
  assert_true(missing_rejected)
  let invalid_rejected = refused(() => {
    let _ : @protocol.CancelSearchTextPayload = @json.from_json({
      "session_key": 7,
      "generation": 1,
    })
  })
  assert_true(invalid_rejected)
  let null_rejected = refused(() => {
    let _ : @protocol.SearchTextPayload = @json.from_json({
      "root": null,
      "query": "moon",
      "regex": false,
      "case_sensitive": false,
      "whole_word": false,
      "include_glob": "",
      "exclude_glob": "",
      "session_key": "search:null",
      "generation": 1,
      "max_results": 20000,
    })
  })
  assert_true(null_rejected)
  let half_error_rejected = refused(() => {
    let _ : @protocol.SearchTextReply = @json.from_json({
      "root": "/work/project",
      "generation": 1,
      "matches": [],
      "match_count": 0,
      "file_count": 0,
      "limit_hit": false,
      "cancelled": false,
      "error_code": "search_failed",
    })
  })
  assert_true(half_error_rejected)
  let empty_error_sentinel_rejected = refused(() => {
    let _ : @protocol.SearchTextReply = @json.from_json({
      "root": "/work/project",
      "generation": 1,
      "matches": [],
      "match_count": 0,
      "file_count": 0,
      "limit_hit": false,
      "cancelled": false,
      "error_code": "",
      "error_message": "",
    })
  })
  assert_true(empty_error_sentinel_rejected)
}

///|
test "workspace replies identify projects and carry refusals" {
  let project : @protocol.Project = {
    id: ProjectId("/home/u/proj"),
    name: "proj",
  }
  let add : @protocol.WorkspaceAddReply = Added(project)
  assert_eq(
    (@json.from_json(ToJson::to_json(add)) : @protocol.WorkspaceAddReply),
    add,
  )
  let success : @protocol.WorkspacesReply = Workspaces(
    [project],
    missing=[],
    conversation_workspace=None,
    chat_root=None,
  )
  @debug.assert_eq(success.to_json(), {
    "workspaces": [{ "id": "/home/u/proj", "name": "proj" }],
  })
  let decoded : @protocol.WorkspacesReply = @json.from_json(success.to_json())
  @debug.assert_eq(decoded, success)
  let refusal : @protocol.WorkspacesReply = WorkspaceError(
    "/w is a linked git worktree; attach the main checkout instead",
  )
  let decoded_refusal : @protocol.WorkspacesReply = @json.from_json(
    refusal.to_json(),
  )
  @debug.assert_eq(decoded_refusal, refusal)
}

///|
test "auth connect replies encode status, cancellation, timeout, and errors" {
  let status : @protocol.AuthStatusPayload = {
    connected: false,
    server_url: Some("https://moonbit365.com"),
    managed_by_env: None,
    user: None,
    device: None,
  }
  let cases : Array[(@protocol.AuthConnectReply, Json)] = [
    (
      Connected(status),
      { "connected": false, "server_url": "https://moonbit365.com" },
    ),
    (Cancelled, { "status": "cancelled" }),
    (TimedOut, { "status": "timed_out" }),
    (Failed("could not open browser"), { "error": "could not open browser" }),
  ]
  for entry in cases {
    let (reply, expected_json) = entry
    @debug.assert_eq(ToJson::to_json(reply), expected_json)
    let decoded : @protocol.AuthConnectReply = @json.from_json(expected_json)
    @debug.assert_eq(decoded, reply)
  }
  for bad in ([{ "status": "unknown" }, { "error": 1 }] : Array[Json]) {
    let rejected = try {
      let _ : @protocol.AuthConnectReply = @json.from_json(bad)
      false
    } catch {
      JsonDecodeError(_) => true
    }
    assert_true(rejected)
  }
}

///|
test "auth action replies keep status shape and carry errors" {
  let success : @protocol.AuthActionReply = AuthStatus({
    connected: false,
    server_url: Some("https://moonbit365.com"),
    managed_by_env: None,
    user: None,
    device: None,
  })
  @debug.assert_eq(ToJson::to_json(success), {
    "connected": false,
    "server_url": "https://moonbit365.com",
  })
  let decoded : @protocol.AuthActionReply = @json.from_json(
    ToJson::to_json(success),
  )
  @debug.assert_eq(decoded, success)
  let refusal : @protocol.AuthActionReply = AuthError(
    "remote access is managed by the environment",
  )
  @debug.assert_eq(ToJson::to_json(refusal), {
    "error": "remote access is managed by the environment",
  })
  let decoded_refusal : @protocol.AuthActionReply = @json.from_json(
    ToJson::to_json(refusal),
  )
  @debug.assert_eq(decoded_refusal, refusal)
  let non_string_error_rejected = try {
    let _ : @protocol.AuthActionReply = @json.from_json({ "error": 1 })
    false
  } catch {
    JsonDecodeError(_) => true
  }
  assert_true(non_string_error_rejected)
}

///|
test "account deletion payload and replies round-trip" {
  let payload : @protocol.AccountDeletePayload = { expected_user_id: "42", }
  @debug.assert_eq(ToJson::to_json(payload), { "expected_user_id": "42" })
  let decoded_payload : @protocol.AccountDeletePayload = @json.from_json(
    ToJson::to_json(payload),
  )
  @debug.assert_eq(decoded_payload, payload)
  let blank_payload_rejected = try {
    let _ : @protocol.AccountDeletePayload = @json.from_json({
      "expected_user_id": "  ",
    })
    false
  } catch {
    JsonDecodeError(_) => true
  }
  assert_true(blank_payload_rejected)
  let delete_cases : Array[(@protocol.AccountDeleteReply, Json)] = [
    (Deleting(cleanup_error=None), { "status": "deleting" }),
    (
      Deleting(cleanup_error=Some("could not remove auth.json")),
      { "status": "deleting", "cleanup_error": "could not remove auth.json" },
    ),
    (ReauthenticationRequired, { "status": "reauthentication_required" }),
    (
      Busy(retry_after_seconds=Some(1)),
      { "status": "busy", "retry_after_seconds": 1 },
    ),
    (Busy(retry_after_seconds=None), { "status": "busy" }),
    (Unavailable, { "status": "unavailable" }),
    (Unauthorized(cleanup_error=None), { "status": "unauthorized" }),
    (
      Unauthorized(cleanup_error=Some("could not clear cache")),
      { "status": "unauthorized", "cleanup_error": "could not clear cache" },
    ),
    (TimedOut, { "status": "timed_out" }),
    (Failed("network error"), { "status": "failed", "error": "network error" }),
  ]
  for entry in delete_cases {
    let (reply, expected_json) = entry
    @debug.assert_eq(ToJson::to_json(reply), expected_json)
    let decoded : @protocol.AccountDeleteReply = @json.from_json(expected_json)
    @debug.assert_eq(decoded, reply)
  }
}

///|
test "worktree creation results keep success compatible and carry refusals" {
  let created : @protocol.WorktreeCreateResult = WorktreeCreatedReply({
    name: "wt-1",
    worktrees: [],
  })
  @debug.assert_eq(created.to_json(), { "name": "wt-1", "worktrees": [] })
  let decoded : @protocol.WorktreeCreateResult = @json.from_json(
    created.to_json(),
  )
  @debug.assert_eq(decoded, created)
  let refused : @protocol.WorktreeCreateResult = WorktreeCreateError(
    "Submodules did not finish initializing within 10 seconds.",
  )
  @debug.assert_eq(refused.to_json(), {
    "error": "Submodules did not finish initializing within 10 seconds.",
  })
  let decoded_refusal : @protocol.WorktreeCreateResult = @json.from_json(
    refused.to_json(),
  )
  @debug.assert_eq(decoded_refusal, refused)
}

///|
test "browse replies keep success compatible and carry refusals" {
  let rooted : @protocol.BrowseDirectoryReply = Listing(path="/", parent=None, entries=[
    "home",
  ])
  // A root listing omits `parent`, matching the retired struct encoding.
  @debug.assert_eq(rooted.to_json(), { "path": "/", "entries": ["home"] })
  let nested : @protocol.BrowseDirectoryReply = Listing(
    path="/home/u",
    parent=Some("/home"),
    entries=[],
  )
  for reply in [rooted, nested] {
    let decoded : @protocol.BrowseDirectoryReply = @json.from_json(
      reply.to_json(),
    )
    @debug.assert_eq(decoded, reply)
  }
  let refusal : @protocol.BrowseDirectoryReply = BrowseError(
    "no such directory: /gone",
  )
  @debug.assert_eq(refusal.to_json(), { "error": "no such directory: /gone" })
  let decoded_refusal : @protocol.BrowseDirectoryReply = @json.from_json(
    refusal.to_json(),
  )
  @debug.assert_eq(decoded_refusal, refusal)
  let drives : @protocol.BrowseDirectoryReply = Drives(entries=["C:", "D:"])
  @debug.assert_eq(drives.to_json(), { "drives": ["C:", "D:"] })
  let decoded_drives : @protocol.BrowseDirectoryReply = @json.from_json(
    drives.to_json(),
  )
  @debug.assert_eq(decoded_drives, drives)
}

///|
test "directory creation payload has explicit required-field semantics" {
  let payload : @protocol.CreateDirectoryPayload = @json.from_json({
    "parent": "/home/u",
    "name": "new project",
    "future_field": true,
  })
  assert_eq(payload.parent, "/home/u")
  assert_eq(payload.name, "new project")
  @debug.assert_eq(payload.to_json(), {
    "parent": "/home/u",
    "name": "new project",
  })
  for
    malformed in (
      [
        {},
        { "parent": "/home/u" },
        { "parent": null, "name": "new project" },
        { "parent": "/home/u", "name": 7 },
      ] : Array[Json]) {
    try {
      let _ : @protocol.CreateDirectoryPayload = @json.from_json(malformed)
    } catch {
      _ => ()
    } noraise {
      _ => fail("expected malformed directory creation payload to fail")
    }
  }
}

///|
test "Git pull-request payload controls optional branch hints explicitly" {
  let payload : @protocol.GitPullRequestPayload = @json.from_json({
    "session": "thread-1",
    "cwd": null,
    "branch_hint": "openseek/wt-1",
    "future_metadata": true,
  })
  assert_eq(payload.session, "thread-1")
  assert_eq(payload.cwd, None)
  assert_eq(payload.branch_hint, Some("openseek/wt-1"))
  @debug.assert_eq(payload.to_json(), {
    "session": "thread-1",
    "branch_hint": "openseek/wt-1",
  })
  let absent : @protocol.GitPullRequestPayload = @json.from_json({
    "session": "thread-2",
  })
  @debug.assert_eq(absent.to_json(), { "session": "thread-2" })
  let missing_session = refused(() => {
    let _ : @protocol.GitPullRequestPayload = @json.from_json({
      "branch_hint": "openseek/wt-1",
    })
  })
  assert_true(missing_session)
  let malformed_hint = refused(() => {
    let _ : @protocol.GitPullRequestPayload = @json.from_json({
      "session": "thread-1",
      "branch_hint": 7,
    })
  })
  assert_true(malformed_hint)
}

///|
test "language payload codecs require every routing coordinate" {
  let opened : @protocol.LspOpenPayload = @json.from_json({
    "session": "thread-1",
    "root": "/work/project",
    "path": "src/main.mbt",
    "future_metadata": true,
  })
  @debug.assert_eq(opened.to_json(), {
    "session": "thread-1",
    "root": "/work/project",
    "path": "src/main.mbt",
  })
  let hovered : @protocol.LspHoverPayload = @json.from_json({
    "session": "thread-1",
    "root": "/work/project",
    "path": "src/main.mbt",
    "line": 8,
    "character": 13,
  })
  @debug.assert_eq(hovered.to_json(), {
    "session": "thread-1",
    "root": "/work/project",
    "path": "src/main.mbt",
    "line": 8,
    "character": 13,
  })
  let symbols : @protocol.WorkspaceSymbolsPayload = @json.from_json({
    "session": "thread-1",
    "root": "/work/project",
    "query": "WorktreeInfo",
  })
  @debug.assert_eq(symbols.to_json(), {
    "session": "thread-1",
    "root": "/work/project",
    "query": "WorktreeInfo",
  })
  let navigation : @protocol.MoonIdeNavigationPayload = @json.from_json({
    "session": "thread-1",
    "root": "/work/project",
    "path": "src/main.mbt",
    "line": 8,
    "column": 13,
  })
  @debug.assert_eq(navigation.to_json(), {
    "session": "thread-1",
    "root": "/work/project",
    "path": "src/main.mbt",
    "line": 8,
    "column": 13,
  })
  let codelens : @protocol.MoonIdeCodeLensPayload = @json.from_json({
    "session": "thread-1",
    "root": "/work/project",
    "path": "src/main.mbt",
    "future_metadata": true,
  })
  @debug.assert_eq(codelens.to_json(), {
    "session": "thread-1",
    "root": "/work/project",
    "path": "src/main.mbt",
  })
  let missing_root = refused(() => {
    let _ : @protocol.LspOpenPayload = @json.from_json({
      "session": "thread-1",
      "path": "src/main.mbt",
    })
  })
  assert_true(missing_root)
  let malformed_position = refused(() => {
    let _ : @protocol.LspHoverPayload = @json.from_json({
      "session": "thread-1",
      "root": "/work/project",
      "path": "src/main.mbt",
      "line": "eight",
      "character": 13,
    })
  })
  assert_true(malformed_position)
  let missing_codelens_path = try {
    let _ : @protocol.MoonIdeCodeLensPayload = @json.from_json({
      "session": "thread-1",
      "root": "/work/project",
    })
    false
  } catch {
    _ => true
  }
  assert_true(missing_codelens_path)
}

///|
test "Moon IDE CodeLens reply preserves explicit action tags" {
  let reply : @protocol.MoonIdeCodeLensReply = @json.from_json({
    "future_metadata": true,
    "lenses": [
      {
        "future_metadata": true,
        "range": {
          "start": { "line": 1, "character": 2 },
          "end": { "line": 1, "character": 8 },
        },
        "title": "Local: 1 reference",
        "action": {
          "kind": "local",
          "position": { "line": 1, "character": 4 },
          "locations": [
            {
              "path": "/work/project/src/main.mbt",
              "start_line": 2,
              "start_column": 5,
              "end_line": 2,
              "end_column": 9,
            },
          ],
        },
      },
      {
        "range": {
          "start": { "line": 3, "character": 0 },
          "end": { "line": 3, "character": 4 },
        },
        "title": "Outside",
        "action": {
          "kind": "outside",
          "position": { "line": 3, "character": 1 },
        },
      },
    ],
  })
  @debug.assert_eq(reply.to_json(), {
    "lenses": [
      {
        "range": {
          "start": { "line": 1, "character": 2 },
          "end": { "line": 1, "character": 8 },
        },
        "title": "Local: 1 reference",
        "action": {
          "kind": "local",
          "position": { "line": 1, "character": 4 },
          "locations": [
            {
              "path": "/work/project/src/main.mbt",
              "start_line": 2,
              "start_column": 5,
              "end_line": 2,
              "end_column": 9,
            },
          ],
        },
      },
      {
        "range": {
          "start": { "line": 3, "character": 0 },
          "end": { "line": 3, "character": 4 },
        },
        "title": "Outside",
        "action": {
          "kind": "outside",
          "position": { "line": 3, "character": 1 },
        },
      },
    ],
  })
  let malformed_payloads : Array[Json] = [
    null,
    {},
    { "lenses": null },
    { "lenses": "not an array" },
    {
      "lenses": [
        {
          "range": {
            "start": { "line": 0, "character": 0 },
            "end": { "line": 0, "character": 1 },
          },
          "action": {
            "kind": "outside",
            "position": { "line": 0, "character": 0 },
          },
        },
      ],
    },
    {
      "lenses": [
        {
          "range": null,
          "title": "Outside",
          "action": {
            "kind": "outside",
            "position": { "line": 0, "character": 0 },
          },
        },
      ],
    },
    {
      "lenses": [
        {
          "range": {
            "start": { "line": 0, "character": 0 },
            "end": { "line": 0, "character": 1 },
          },
          "title": null,
          "action": {
            "kind": "outside",
            "position": { "line": 0, "character": 0 },
          },
        },
      ],
    },
    {
      "lenses": [
        {
          "range": {
            "start": { "line": 0, "character": 0 },
            "end": { "line": 0, "character": 1 },
          },
          "title": "Outside",
          "action": null,
        },
      ],
    },
    {
      "lenses": [
        {
          "range": {
            "start": { "line": 0, "character": 0 },
            "end": { "line": 0, "character": 1 },
          },
          "title": "Unknown",
          "action": {
            "kind": "renamed",
            "position": { "line": 0, "character": 0 },
          },
        },
      ],
    },
    {
      "lenses": [
        {
          "range": {
            "start": { "line": 0, "character": 0 },
            "end": { "line": 0, "character": 1 },
          },
          "title": "Local",
          "action": {
            "kind": "local",
            "position": { "line": 0, "character": 0 },
          },
        },
      ],
    },
  ]
  for malformed in malformed_payloads {
    let rejected = try {
      let _ : @protocol.MoonIdeCodeLensReply = @json.from_json(malformed)
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
test "Moon package-graph codecs keep routing and outcome explicit" {
  let payload : @protocol.MoonPackageGraphPayload = @json.from_json({
    "session": "thread-1",
    "root": "/work/project",
    "path": "nested/moon.mod",
    "future_metadata": true,
  })
  @debug.assert_eq(payload.to_json(), {
    "session": "thread-1",
    "root": "/work/project",
    "path": "nested/moon.mod",
  })
  let missing_path = try {
    let _ : @protocol.MoonPackageGraphPayload = @json.from_json({
      "session": "thread-1",
      "root": "/work/project",
    })
    false
  } catch {
    _ => true
  }
  assert_true(missing_path)
  let source : @protocol.MoonPackageGraphReply = PackageGraphSource(
    source="{\"status\":\"success\"}",
  )
  @debug.assert_eq(source.to_json(), {
    "kind": "source",
    "source": "{\"status\":\"success\"}",
  })
  let decoded_source : @protocol.MoonPackageGraphReply = @json.from_json(
    source.to_json(),
  )
  assert_eq(decoded_source, source)
  let failure : @protocol.MoonPackageGraphReply = PackageGraphError(
    message="moon tree failed",
  )
  @debug.assert_eq(failure.to_json(), {
    "kind": "error",
    "message": "moon tree failed",
  })
  let decoded_failure : @protocol.MoonPackageGraphReply = @json.from_json(
    failure.to_json(),
  )
  assert_eq(decoded_failure, failure)
  let missing_source = try {
    let _ : @protocol.MoonPackageGraphReply = @json.from_json({
      "kind": "source",
    })
    false
  } catch {
    _ => true
  }
  assert_true(missing_source)
  let unknown_kind = try {
    let _ : @protocol.MoonPackageGraphReply = @json.from_json({
      "kind": "cancelled",
    })
    false
  } catch {
    _ => true
  }
  assert_true(unknown_kind)
}

///|
test "worktree replies name every member and ignore legacy fields" {
  let openseek : @protocol.WorktreeInfo = @json.from_json({
    "name": "wt-1",
    "branch": "openseek/wt-1",
    "base": "abc",
    "sessions": ["session-1", "session-2"],
    "path": "/work/project/.worktrees/wt-1",
    "present": true,
    "future_metadata": true,
  })
  assert_eq(openseek.sessions, ["session-1", "session-2"])
  @debug.assert_eq(openseek.to_json(), {
    "name": "wt-1",
    "branch": "openseek/wt-1",
    "base": "abc",
    "sessions": ["session-1", "session-2"],
    "path": "/work/project/.worktrees/wt-1",
    "present": true,
  })
  let ownerless : @protocol.WorktreeInfo = @json.from_json({
    "name": "legacy",
    "branch": "openseek/legacy",
    "base": "ghi",
    "sessions": [],
    "path": "/work/project/.worktrees/legacy",
    "present": false,
  })
  assert_eq(ownerless.sessions, [])
  // The member list is part of every row; a reply without it is not one
  // this client can place conversations from.
  let missing_members = refused(() => {
    let _ : @protocol.WorktreeInfo = @json.from_json({
      "name": "wt-3",
      "branch": "openseek/wt-3",
      "base": "mno",
      "path": "/work/project/.worktrees/wt-3",
      "present": true,
    })
  })
  assert_true(missing_members)
  let malformed_member = refused(() => {
    let _ : @protocol.WorktreeInfo = @json.from_json({
      "name": "wt-3",
      "branch": "openseek/wt-3",
      "base": "mno",
      "sessions": [42],
      "path": "/work/project/.worktrees/wt-3",
      "present": true,
    })
  })
  assert_true(malformed_member)
  let malformed_present = refused(() => {
    let _ : @protocol.WorktreeInfo = @json.from_json({
      "name": "wt-3",
      "branch": "openseek/wt-3",
      "base": "mno",
      "sessions": [],
      "path": "/work/project/.worktrees/wt-3",
      "present": "yes",
    })
  })
  assert_true(malformed_present)
}

///|
test "Git history and commit-change protocol round-trip immutable identities" {
  let snapshot : @protocol.GitHistorySnapshot = {
    head: Some("1111111111111111111111111111111111111111"),
    branch: Some("feature/graph"),
    refs: [
      {
        name: "feature/graph",
        revision: "1111111111111111111111111111111111111111",
        kind: "current",
      },
    ],
    tips: ["1111111111111111111111111111111111111111"],
  }
  let history : @protocol.GitHistoryReply = {
    repository: true,
    snapshot,
    commits: [
      {
        id: "1111111111111111111111111111111111111111",
        parent_ids: ["0000000000000000000000000000000000000000"],
        subject: "Add graph",
        author: "OpenSeek",
        authored_at: "2026-08-19T10:00:00+08:00",
      },
    ],
    has_more: true,
  }
  let decoded : @protocol.GitHistoryReply = @json.from_json(history.to_json())
  assert_eq(decoded, history)
  let payload : @protocol.GitHistoryPayload = {
    session: "s1",
    workspace: "/workspace",
    snapshot: Some(snapshot),
    skip: 50,
    limit: 50,
  }
  let decoded_payload : @protocol.GitHistoryPayload = @json.from_json(
    payload.to_json(),
  )
  assert_eq(decoded_payload, payload)
  let commit_payload : @protocol.GitCommitChangesPayload = {
    session: "s1",
    workspace: Some("/workspace"),
    commit: "1111111111111111111111111111111111111111",
  }
  let decoded_commit_payload : @protocol.GitCommitChangesPayload = @json.from_json(
    commit_payload.to_json(),
  )
  assert_eq(decoded_commit_payload, commit_payload)
  let changes : @protocol.GitCommitChangesReply = {
    commit: "1111111111111111111111111111111111111111",
    parent: Some("0000000000000000000000000000000000000000"),
    changes: [
      {
        path: "src/new.mbt",
        original_path: Some("src/old.mbt"),
        status: "renamed",
        kind: "file",
      },
    ],
  }
  let decoded_changes : @protocol.GitCommitChangesReply = @json.from_json(
    changes.to_json(),
  )
  assert_eq(decoded_changes, changes)
}

///|
test "Git history codecs ignore unknown fields and omit absent optionals" {
  let payload : @protocol.GitHistoryPayload = @json.from_json({
    "session": "s1",
    "workspace": "/workspace",
    "snapshot": null,
    "skip": 0,
    "limit": 0,
    "future_payload": true,
  })
  @debug.assert_eq(payload.to_json(), {
    "session": "s1",
    "workspace": "/workspace",
    "skip": 0,
    "limit": 0,
  })
  let commit_payload : @protocol.GitCommitChangesPayload = @json.from_json({
    "session": "s1",
    "workspace": null,
    "commit": "1111111111111111111111111111111111111111",
    "future_payload": true,
  })
  @debug.assert_eq(commit_payload.to_json(), {
    "session": "s1",
    "commit": "1111111111111111111111111111111111111111",
  })
  let history : @protocol.GitHistoryReply = @json.from_json({
    "repository": true,
    "snapshot": {
      "head": null,
      "branch": null,
      "refs": [
        {
          "name": "HEAD",
          "revision": "1111111111111111111111111111111111111111",
          "kind": "head",
          "future_ref": true,
        },
      ],
      "tips": ["1111111111111111111111111111111111111111"],
      "future_snapshot": true,
    },
    "commits": [
      {
        "id": "1111111111111111111111111111111111111111",
        "parent_ids": [],
        "subject": "Initial commit",
        "author": "OpenSeek",
        "authored_at": "2026-08-19T10:00:00+08:00",
        "future_commit": true,
      },
    ],
    "has_more": false,
    "future_reply": true,
  })
  @debug.assert_eq(history.to_json(), {
    "repository": true,
    "snapshot": {
      "refs": [
        {
          "name": "HEAD",
          "revision": "1111111111111111111111111111111111111111",
          "kind": "head",
        },
      ],
      "tips": ["1111111111111111111111111111111111111111"],
    },
    "commits": [
      {
        "id": "1111111111111111111111111111111111111111",
        "parent_ids": [],
        "subject": "Initial commit",
        "author": "OpenSeek",
        "authored_at": "2026-08-19T10:00:00+08:00",
      },
    ],
    "has_more": false,
  })
  let changes : @protocol.GitCommitChangesReply = @json.from_json({
    "commit": "1111111111111111111111111111111111111111",
    "parent": null,
    "changes": [
      {
        "path": "README.md",
        "original_path": null,
        "status": "added",
        "kind": "file",
        "future_change": true,
      },
    ],
    "future_reply": true,
  })
  @debug.assert_eq(changes.to_json(), {
    "commit": "1111111111111111111111111111111111111111",
    "changes": [{ "path": "README.md", "status": "added", "kind": "file" }],
  })
}

///|
test "Git history codecs reject missing, null, and malformed required data" {
  let missing_workspace = refused(() => {
    let _ : @protocol.GitHistoryPayload = @json.from_json({
      "session": "s1",
      "skip": 0,
      "limit": 50,
    })
  })
  assert_true(missing_workspace)
  let null_commit = refused(() => {
    let _ : @protocol.GitCommitChangesPayload = @json.from_json({
      "session": "s1",
      "commit": null,
    })
  })
  assert_true(null_commit)
  let malformed_ref = refused(() => {
    let _ : @protocol.GitHistoryRef = @json.from_json({
      "name": "HEAD",
      "revision": "1111111111111111111111111111111111111111",
      "kind": 1,
    })
  })
  assert_true(malformed_ref)
  let null_refs = refused(() => {
    let _ : @protocol.GitHistorySnapshot = @json.from_json({
      "refs": null,
      "tips": [],
    })
  })
  assert_true(null_refs)
  let malformed_parent = refused(() => {
    let _ : @protocol.GitHistoryCommit = @json.from_json({
      "id": "1111111111111111111111111111111111111111",
      "parent_ids": [1],
      "subject": "Initial commit",
      "author": "OpenSeek",
      "authored_at": "2026-08-19T10:00:00+08:00",
    })
  })
  assert_true(malformed_parent)
  let null_snapshot = refused(() => {
    let _ : @protocol.GitHistoryReply = @json.from_json({
      "repository": true,
      "snapshot": null,
      "commits": [],
      "has_more": false,
    })
  })
  assert_true(null_snapshot)
  let missing_status = refused(() => {
    let _ : @protocol.GitHistoricalChange = @json.from_json({
      "path": "README.md",
      "kind": "file",
    })
  })
  assert_true(missing_status)
  let malformed_change = refused(() => {
    let _ : @protocol.GitCommitChangesReply = @json.from_json({
      "commit": "1111111111111111111111111111111111111111",
      "changes": [{ "path": "README.md", "status": false, "kind": "file" }],
    })
  })
  assert_true(malformed_change)
}

///|
test "a run's close keeps its outcome and reports only the evidence it has" {
  // Absent, not null, for evidence a close does not have: that is what a host
  // writes for a turn with no answer and no process exit, and what an older
  // one writes for a field it never had.
  let bare : @protocol.FinishedPayload = {
    run_id: "r1",
    status: "failed",
    answer: None,
    exit_code: None,
  }
  @debug.assert_eq(bare.to_json(), { "run_id": "r1", "status": "failed" })
  let full : @protocol.FinishedPayload = {
    run_id: "r1",
    status: "finished",
    answer: Some("done"),
    exit_code: Some(0),
  }
  @debug.assert_eq(full.to_json(), {
    "run_id": "r1",
    "status": "finished",
    "answer": "done",
    "exit_code": 0,
  })

  // Every way of not reporting the optionals decodes the same, and a field a
  // newer host added is read past rather than refused.
  for
    thin in (
      [
        { "run_id": "r1", "status": "failed" },
        { "run_id": "r1", "status": "failed", "answer": null },
        { "run_id": "r1", "status": "failed", "exit_code": "9" },
        { "run_id": "r1", "status": "failed", "settled_by_a_newer_host": true },
      ] : Array[Json]) {
    let decoded : @protocol.FinishedPayload = @json.from_json(thin)
    assert_eq(decoded.run_id, "r1")
    assert_eq(decoded.status, "failed")
    assert_eq(decoded.answer, None)
    assert_eq(decoded.exit_code, None)
  }

  // The run and its outcome are the message. A report naming neither settles
  // anything, so it is refused rather than closing a run as "".
  for incomplete in ([{ "status": "failed" }, { "run_id": "r1" }] : Array[Json]) {
    let refused = try {
      let _ : @protocol.FinishedPayload = @json.from_json(incomplete)
      false
    } catch {
      _ => true
    }
    assert_true(refused)
  }
}

///|
test "a cancel reply spells \"nothing was open\" by omission" {
  let matched : @protocol.CancelReply = { run_id: Some("r1"), }
  @debug.assert_eq(matched.to_json(), { "run_id": "r1" })

  // Not `{"run_id": null}`: the key's absence IS the answer, so a reader that
  // only checks for the key agrees with one that inspects its value.
  let unmatched : @protocol.CancelReply = { run_id: None, }
  @debug.assert_eq(unmatched.to_json(), Json::empty_object())

  // Nothing here is worth failing a Stop over: every shape that is not a run
  // id decodes as "no run was cancelled", and a newer host's extra keys are
  // ignored rather than refused.
  for
    absent in (
      [
        Json::empty_object(),
        { "run_id": null },
        { "run_id": 7 },
        { "run_id": ["r1"] },
        { "cancelled": true, "withdrew_pending_prompt": false },
      ] : Array[Json]) {
    let decoded : @protocol.CancelReply = @json.from_json(absent)
    assert_eq(decoded.run_id, None)
  }
  let decoded : @protocol.CancelReply = @json.from_json({
    "run_id": "r1",
    "cancelled": true,
  })
  assert_eq(decoded.run_id, Some("r1"))

  // A reply that is not an object at all is a different host speaking a
  // different protocol, and that is worth refusing.
  let refused = try {
    let _ : @protocol.CancelReply = @json.from_json(Json("r1"))
    false
  } catch {
    _ => true
  }
  assert_true(refused)
}

///|
test "a reconnect settlement is refused unless it names run, session and outcome" {
  let bare : @protocol.RunSettlementPayload = {
    run_id: "r1",
    session: "s1",
    submission_id: None,
    status: "cancelled",
    exit_code: None,
  }
  @debug.assert_eq(bare.to_json(), {
    "run_id": "r1",
    "session": "s1",
    "status": "cancelled",
  })
  let full : @protocol.RunSettlementPayload = {
    run_id: "r1",
    session: "s1",
    submission_id: Some("sub-1"),
    status: "failed",
    exit_code: Some(9),
  }
  @debug.assert_eq(full.to_json(), {
    "run_id": "r1",
    "session": "s1",
    "status": "failed",
    "submission_id": "sub-1",
    "exit_code": 9,
  })
  let decoded : @protocol.RunSettlementPayload = @json.from_json({
    "run_id": "r1",
    "session": "s1",
    "status": "failed",
    "submission_id": null,
    "exit_code": true,
    "queued_by_a_newer_host": 1,
  })
  assert_eq(decoded.submission_id, None)
  assert_eq(decoded.exit_code, None)
  assert_eq(decoded.status, "failed")

  // A row that cannot be matched against a caller's selectors, or that names
  // no outcome, would settle the wrong run or none: refuse it.
  for
    incomplete in (
      [
        { "session": "s1", "status": "failed" },
        { "run_id": "r1", "status": "failed" },
        { "run_id": "r1", "session": "s1" },
      ] : Array[Json]) {
    let refused = try {
      let _ : @protocol.RunSettlementPayload = @json.from_json(incomplete)
      false
    } catch {
      _ => true
    }
    assert_true(refused)
  }
}

///|
test "terminal input encodes and decodes exactly one data field" {
  let text : @protocol.TerminalInputPayload = {
    id: "terminal-7",
    data: Some("ls\n"),
    data_base64: None,
  }
  @debug.assert_eq(text.to_json(), { "id": "terminal-7", "data": "ls\n" })
  let decoded_text : @protocol.TerminalInputPayload = @json.from_json(
    text.to_json(),
  )
  assert_eq(decoded_text, text)
  let binary : @protocol.TerminalInputPayload = {
    id: "terminal-8",
    data: None,
    data_base64: Some("AA=="),
  }
  @debug.assert_eq(binary.to_json(), {
    "id": "terminal-8",
    "data_base64": "AA==",
  })
  let decoded_binary : @protocol.TerminalInputPayload = @json.from_json(
    binary.to_json(),
  )
  assert_eq(decoded_binary, binary)
  for
    invalid in (
      [
        { "id": "terminal-9" },
        { "id": "terminal-9", "data": null, "data_base64": null },
        { "id": "terminal-9", "data": "x", "data_base64": "eA==" },
      ] : Array[Json]) {
    let rejected = refused(() => {
      let _ : @protocol.TerminalInputPayload = @json.from_json(invalid)
    })
    assert_true(rejected)
  }
}

///|
test "file stats keep missing, present, and failed distinct on the wire" {
  let reply : @protocol.StatFilesReply = {
    stats: [
      { path: "/work/gone.mbt", signature: Missing, },
      { path: "/work/here.mbt", signature: Present("12:34"), },
      { path: "/work/locked.mbt", signature: Failed("permission denied"), },
    ],
  }
  let wire : Json = {
    "stats": [
      { "path": "/work/gone.mbt", "signature": { "kind": "missing" } },
      {
        "path": "/work/here.mbt",
        "signature": { "kind": "present", "sig": "12:34" },
      },
      {
        "path": "/work/locked.mbt",
        "signature": { "kind": "failed", "message": "permission denied" },
      },
    ],
  }
  @debug.assert_eq(reply.to_json(), wire)
  let decoded : @protocol.StatFilesReply = @json.from_json(wire)
  @debug.assert_eq(decoded, reply)
  // An empty signature string is not a deleted-file sentinel any more; a
  // reply spelled that way is malformed rather than silently "deleted".
  let legacy : @protocol.StatFilesReply = @json.from_json({
    "stats": [{ "path": "/work/gone.mbt", "sig": "" }],
  }) catch {
    _ => return
  }
  fail("an empty signature must not decode: \{Repr(legacy)}")
}

///|
test "workspace snapshots preserve managed chat roots and reject malformed metadata" {
  let root = "/app-data/workspaces"
  let reply : @protocol.WorkspacesReply = Workspaces(
    [{ id: ProjectId(root + "/one"), name: "org/one", }],
    missing=[root + "/one"],
    conversation_workspace=Some("/home/user/.openseek/conversation/workspaces"),
    chat_root=Some(Ready(root)),
  )
  let decoded : @protocol.WorkspacesReply = @json.from_json(reply.to_json())
  assert_eq(decoded, reply)
  let changed : @protocol.WorkspacesChangedPayload = {
    workspaces: [{ id: ProjectId(root + "/one"), name: "org/one", }],
    chat_root: Some(Ready(root)),
  }
  let decoded_change : @protocol.WorkspacesChangedPayload = @json.from_json(
    changed.to_json(),
  )
  assert_eq(decoded_change, changed)
  for
    wire in (
      [{ "workspaces": [], "chat_root": 42 }, { "workspaces": null }, {}] :
      Array[Json]) {
    assert_true(
      refused(() => {
        let _ : @protocol.WorkspacesReply = @json.from_json(wire)
      }),
    )
    assert_true(
      refused(() => {
        let _ : @protocol.WorkspacesChangedPayload = @json.from_json(wire)
      }),
    )
  }
  let absent : @protocol.WorkspacesChangedPayload = @json.from_json({
    "workspaces": [],
  })
  let nullable : @protocol.WorkspacesChangedPayload = @json.from_json({
    "workspaces": [],
    "chat_root": null,
  })
  assert_eq(absent.chat_root, None)
  assert_eq(nullable.chat_root, None)
  @debug.assert_eq(absent.to_json(), { "workspaces": [] })
}

///|
test "chat metadata failure remains distinct from a failed workspace snapshot" {
  let reply : @protocol.WorkspacesReply = Workspaces(
    [{ id: ProjectId("/user/project"), name: "project", }],
    missing=[],
    conversation_workspace=None,
    chat_root=Some(Failed("permission denied")),
  )
  let decoded : @protocol.WorkspacesReply = @json.from_json(reply.to_json())
  assert_eq(decoded, reply)
  let changed : @protocol.WorkspacesChangedPayload = {
    workspaces: [{ id: ProjectId("/user/project"), name: "project", }],
    chat_root: Some(Failed("permission denied")),
  }
  let decoded : @protocol.WorkspacesChangedPayload = @json.from_json(
    changed.to_json(),
  )
  assert_eq(decoded, changed)
  assert_true(
    refused(() => {
      let _ : @protocol.WorkspacesReply = @json.from_json({
        "workspaces": [],
        "chat_root": { "error": 42 },
      })
    }),
  )
}

///|
test "editor target codecs require absolute paths and validate optional positions" {
  let target : @protocol.OpenPathEditorTarget = @json.from_json({
    "path": "/outside/notes.md",
    "line": null,
    "column": null,
    "future": true,
  })
  @debug.assert_eq(target.to_json(), { "path": "/outside/notes.md" })
  for
    raw in (
      [
        {},
        { "path": null },
        { "path": "" },
        { "path": "notes.md" },
        { "path": 7 },
        { "path": "/outside/notes.md", "line": "2" },
        { "path": "/outside/notes.md", "column": false },
      ] : Array[Json]) {
    let decoded : @protocol.OpenPathEditorTarget? = Some(@json.from_json(raw)) catch {
      _ => None
    }
    assert_true(decoded is None)
  }
}

///|
test "detached worktree replies omit branch and reject malformed branch values" {
  let json : Json = {
    "name": "wt-1",
    "base": "abc",
    "sessions": ["s1"],
    "path": "/repo/.worktrees/wt-1",
    "present": true,
  }
  let detached : @protocol.WorktreeInfo = @json.from_json(json)
  assert_eq(detached.branch, None)
  @debug.assert_eq(detached.to_json(), json)
  let null_branch : @protocol.WorktreeInfo = @json.from_json({
    "name": "wt-1",
    "branch": null,
    "base": "abc",
    "sessions": ["s1"],
    "path": "/repo/.worktrees/wt-1",
    "present": true,
  })
  assert_eq(null_branch.branch, None)
  @debug.assert_eq(null_branch.to_json(), json)
  for branch in [Json(""), Json(42), Json(false)] {
    assert_true(
      refused(() => {
        let _ : @protocol.WorktreeInfo = @json.from_json({
          "name": "wt-1",
          "branch": branch,
          "base": "abc",
          "sessions": [],
          "path": "/repo/.worktrees/wt-1",
          "present": true,
        })
      }),
    )
  }
}

///|
test "browser payload requires typed fields and ignores unknown fields" {
  for
    url in [
      "https://example.com/", "file:///tmp/index.html", "file:///tmp/a.pdf",
    ] {
    let payload : @protocol.BrowserOpenPayload = {
      id: 4,
      url,
      dark: false,
      session: None,
      request: None,
    }
    let decoded : @protocol.BrowserOpenPayload = @json.from_json(
      payload.to_json(),
    )
    assert_eq(decoded, payload)
    // The owning conversation travels when the dock has one, and is left
    // out, not sent empty, when it does not.
    assert_true(
      payload.to_json() is Object(fields) && !fields.contains("session"),
    )
    let owned : @protocol.BrowserOpenPayload = {
      ..payload,
      session: Some("s-1"),
      request: Some("r-1"),
    }
    let decoded : @protocol.BrowserOpenPayload = @json.from_json(
      owned.to_json(),
    )
    assert_eq(decoded, owned)
    let extra : @protocol.BrowserOpenPayload = @json.from_json({
      "id": 4,
      "url": url,
      "dark": false,
      "unknown": null,
    })
    assert_eq(extra, payload)
  }
  let invalid : Array[Json] = [
    null,
    { "id": 4, "dark": false },
    { "id": 4, "url": null, "dark": false },
    { "id": 4, "url": 42, "dark": false },
    { "url": "file:///tmp/a.pdf", "dark": false },
    { "id": "4", "url": "file:///tmp/a.pdf", "dark": false },
    { "id": null, "url": "file:///tmp/a.pdf", "dark": false },
    { "id": 4, "url": "file:///tmp/a.pdf" },
    { "id": 4, "url": "file:///tmp/a.pdf", "dark": null },
    { "id": 4, "url": "file:///tmp/a.pdf", "dark": "false" },
    { "id": 4, "url": "file:///tmp/a.pdf", "dark": false, "session": null },
    { "id": 4, "url": "file:///tmp/a.pdf", "dark": false, "session": 7 },
    { "id": 4, "url": "file:///tmp/a.pdf", "dark": false, "request": null },
  ]
  for json in invalid {
    assert_true(
      refused(() => {
        let _ : @protocol.BrowserOpenPayload = @json.from_json(json)
      }),
    )
  }
}

///|
test "Moon IDE location classification round trips and rejects malformed fields" {
  for is_test in [None, Some(false), Some(true)] {
    let location : @protocol.MoonIdeLocation = {
      path: "/workspace/main.mbt",
      start_line: 2,
      start_column: 3,
      end_line: 2,
      end_column: 9,
      is_test,
    }
    let decoded : @protocol.MoonIdeLocation = @json.from_json(
      location.to_json(),
    )
    assert_eq(decoded, location)
    if is_test is None {
      assert_false(location.to_json().stringify().contains("is_test"))
    }
  }
  for invalid in [null, Json("true"), Json(1)] {
    let json : Json = {
      "path": "/workspace/main.mbt",
      "start_line": 2,
      "start_column": 3,
      "end_line": 2,
      "end_column": 9,
      "is_test": invalid,
    }
    assert_true(
      refused(() => {
        let _ : @protocol.MoonIdeLocation = @json.from_json(json)
      }),
    )
  }
}

///|
test "file read limits are optional and round trip only when requested" {
  for
    payload in [
      ({ "path": "/work/page.html" } : Json),
      { "path": "/work/page.html", "max_bytes": null },
    ] {
    let request : @protocol.ReadFilePayload = @json.from_json(payload)
    assert_eq(request.max_bytes, None)
    @debug.assert_eq(request.to_json(), { "path": "/work/page.html" })
  }
  let request : @protocol.ReadFilePayload = @json.from_json({
    "path": "page.html",
    "root": "/work",
    "max_bytes": Json(8 * 1024 * 1024),
  })
  assert_eq(request.max_bytes, Some(8 * 1024 * 1024))
  @debug.assert_eq(@json.from_json(request.to_json()), request)
  let malformed = try {
    let _ : @protocol.ReadFilePayload = @json.from_json({
      "path": "page.html",
      "max_bytes": "large",
    })
    false
  } catch {
    _ => true
  }
  assert_true(malformed)
}

///|
test "update restart outcomes, interruption and large byte counts round-trip" {
  for
    reply in [
      @protocol.ApplyUpdateReply::CloseWindow,
      RestartRequested,
      RetryRestart(reason="busy"),
    ] {
    assert_eq(
      (@json.from_json(reply.to_json()) : @protocol.ApplyUpdateReply),
      reply,
    )
  }
  let interrupted : @protocol.CheckUpdateReply = InstallInterrupted(
    version="1.2.3",
  )
  assert_eq(
    (@json.from_json(interrupted.to_json()) : @protocol.CheckUpdateReply),
    interrupted,
  )
  let progress : @protocol.UpdateDownloadProgressPayload = {
    downloaded_bytes: 3100000000L,
    total_bytes: Some(3200000000L),
  }
  assert_eq(
    (
      @json.from_json(progress.to_json()) :
      @protocol.UpdateDownloadProgressPayload),
    progress,
  )
}

///|
test "GitHub repository pages preserve optional links and omitted account fields" {
  let page : @protocol.GithubRepositoryPage = @json.from_json({
    "connected": false,
    "has_more": false,
    "repos": [],
    "authorize_url": null,
    "sso_url": null,
    "login": null,
  })
  assert_true(page.authorize_url is None && !page.partial)
  guard ToJson::to_json(page) is Object(fields) else { fail("expected a page") }
  assert_false(fields.contains("authorize_url"))
  assert_false(fields.contains("connector_id"))
  let authorized = {
    ..page,
    connector_id: Some("host:github"),
    authorize_url: Some("https://github.com/"),
  }
  let decoded : @protocol.GithubRepositoryPage = @json.from_json(
    ToJson::to_json(authorized),
  )
  assert_eq(decoded.authorize_url, authorized.authorize_url)
  assert_eq(decoded.connector_id, authorized.connector_id)
}

///|
test "GitHub import validates successful replies and preserves typed errors" {
  let request : @protocol.GithubImportRequest = Reopen("example/core")
  let restored : @protocol.GithubImportRequest = @json.from_json(
    ToJson::to_json(request),
  )
  @debug.assert_eq(restored, request)
  for
    wire in (
      [
        { "kind": "project", "id": "", "name": "example/core" },
        { "kind": "branches", "data": { "branches": [42], "has_more": false } },
        { "kind": "repositories", "data": null },
        { "kind": "failed", "status": 200 },
        { "status": 200, "data": null },
      ] : Array[Json]) {
    assert_true(
      refused(() => {
        let _ : @protocol.GithubImportReply = @json.from_json(wire)
      }),
    )
  }
  for
    reply in (
      [
        Project({ id: ProjectId("/core"), name: "example/core", }),
        Repositories({
          connected: true,
          connector_id: None,
          repos: [],
          has_more: false,
          authorize_url: None,
          login: None,
          partial: false,
          sso_url: None,
        }),
        Branches({ branches: ["main"], has_more: false, }),
        Detached,
        Failed(403, Some("https://github.com/sso")),
        Failed(502, None),
      ] : Array[@protocol.GithubImportReply]) {
    let decoded : @protocol.GithubImportReply = @json.from_json(
      ToJson::to_json(reply),
    )
    @debug.assert_eq(ToJson::to_json(decoded), ToJson::to_json(reply))
  }
}
