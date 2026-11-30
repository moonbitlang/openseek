///|
test "json_escape_aware_rg_pattern covers JSON-escaped punctuation and unicode" {
  let quoted = json_escape_aware_rg_pattern("say \"hi\" \\ a/b")
  assert_true(quoted.contains("\\\\\""))
  assert_true(quoted.contains("\\\\\\\\"))
  assert_true(quoted.contains("\\\\?/"))
  let unicode = json_escape_aware_rg_pattern("中文")
  assert_true(unicode.contains("\\\\u4e2d"))
  assert_true(unicode.contains("\\\\u6587"))
  let emoji = json_escape_aware_rg_pattern("😀")
  assert_true(emoji.contains("\\\\ud83d\\\\ude00"))
}

///|
test "extract_visible_message_text accepts only user and assistant visible text" {
  // Header, tool_result, runtime_notice, summary, terminal are ignored.
  assert_eq(
    extract_visible_message_text(
      "{\"version\":1,\"id\":\"s1\",\"system_prompt\":\"ceramic gasket\"}",
    ),
    None,
  )
  assert_eq(
    extract_visible_message_text(
      "{\"sequence\":4,\"ts\":1,\"item\":{\"kind\":\"tool_result\",\"payload\":{\"tool_call_id\":\"c1\",\"tool_name\":\"read\",\"content\":\"ceramic gasket\",\"is_error\":false}}}",
    ),
    None,
  )
  assert_eq(
    extract_visible_message_text(
      "{\"sequence\":2,\"ts\":1,\"item\":{\"kind\":\"runtime_notice\",\"payload\":{\"content\":\"ceramic gasket\"}}}",
    ),
    None,
  )
  assert_eq(
    extract_visible_message_text(
      "{\"sequence\":9,\"ts\":1,\"item\":{\"kind\":\"summary\",\"payload\":{\"content\":\"ceramic gasket\",\"from_sequence\":1,\"to_sequence\":7}}}",
    ),
    None,
  )
  assert_eq(
    extract_visible_message_text(
      "{\"sequence\":7,\"ts\":1,\"item\":{\"kind\":\"terminal\",\"payload\":{\"kind\":\"finished\",\"message\":\"ceramic gasket\"}}}",
    ),
    None,
  )
  // Assistant with only tool_calls and reasoning_content produces None.
  assert_eq(
    extract_visible_message_text(
      "{\"sequence\":3,\"ts\":1,\"item\":{\"kind\":\"assistant\",\"payload\":{\"content\":\"\",\"tool_calls\":[{\"id\":\"c1\",\"name\":\"read\",\"arguments\":\"{\\\"path\\\":\\\"ceramic gasket\\\"}\"}],\"reasoning_content\":\"ceramic gasket\"}}}",
    ),
    None,
  )
  // Assistant visible content is extracted (ignoring reasoning_content).
  assert_eq(
    extract_visible_message_text(
      "{\"sequence\":6,\"ts\":1,\"item\":{\"kind\":\"assistant\",\"payload\":{\"content\":\"Use the ceramic gasket.\",\"tool_calls\":[],\"reasoning_content\":\"hidden thought\"}}}",
    ),
    Some((Assistant, "Use the ceramic gasket.")),
  )
  // User multi-part content extracts text parts and skips image base64 data.
  assert_eq(
    extract_visible_message_text(
      "{\"sequence\":1,\"ts\":1,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":[{\"type\":\"text\",\"text\":\"Check gasket\"},{\"type\":\"image\",\"media_type\":\"image/png\",\"data\":\"ceramic gasket base64\"}]}}}",
    ),
    Some((User, "Check gasket")),
  )
  // User shell command envelope exposes only `$ <command>`, not stdout payload.
  let shell_encoded = @command_context.encode(
    "git status",
    Ok({
      exit_code: Some(0),
      text: "ceramic gasket only in shell output",
      output_limit_reached: false,
    }),
  )
  let shell_line : Json = {
    "sequence": 1,
    "ts": 1,
    "item": { "kind": "user", "payload": { "content": shell_encoded } },
  }
  assert_eq(
    extract_visible_message_text(shell_line.stringify()),
    Some((User, "$ git status")),
  )
  // User mentions envelope strips XML attributes while preserving prompt + comments.
  let mention_line : Json = {
    "sequence": 1,
    "ts": 1,
    "item": {
      "kind": "user",
      "payload": {
        "content": "Review this\n\n<user_mentions>\n<file path=\"ceramic_gasket.mbt\"/>\n<annotation file=\"a.mbt\" lines=\"1-2\">\n<quote>\nquoted code\n</quote>\n<user_comment>\nNeeds copper washer\n</user_comment>\n</annotation>\n</user_mentions>",
      },
    },
  }
  assert_eq(
    extract_visible_message_text(mention_line.stringify()),
    Some((User, "Review this\nNeeds copper washer")),
  )
}

///|
test "build_session_excerpt bounds long messages and computes exact highlight span" {
  let prefix = "a".repeat(80)
  let suffix = "b".repeat(120)
  let text = "\{prefix} Use the ceramic gasket. \{suffix}"
  guard build_session_excerpt(text, "CERAMIC GASKET", Assistant)
    is Some(excerpt) else {
    fail("expected excerpt")
  }
  assert_eq(excerpt.role, Assistant)
  assert_true(excerpt.text.has_prefix("…"))
  assert_true(excerpt.text.has_suffix("…"))
  assert_eq(
    excerpt.text[excerpt.match_start:excerpt.match_end].to_owned(),
    "ceramic gasket",
  )
}

///|
async test "search_session_bodies finds escaped JSON text, filters metadata, and picks first verified match" {
  let dir = @fs.tmpdir(prefix="openseek-session-body-search-")
  defer @fs.remove(dir, recursive=true)
  let sessions_dir = dir + "/.openseek/sessions"
  // Session 1: acceptance example + earlier false positive in tool_result + second assistant match.
  let s1_dir = sessions_dir + "/s-release"
  @fs.mkdir(s1_dir, recursive=true)
  let s1_lines = [
    "{\"version\":1,\"id\":\"s-release\",\"system_prompt\":\"ceramic gasket in system prompt\"}",
    "{\"sequence\":1,\"ts\":1,\"item\":{\"kind\":\"assistant\",\"payload\":{\"content\":\"\",\"tool_calls\":[{\"id\":\"c1\",\"name\":\"read\",\"arguments\":\"{\\\"q\\\":\\\"ceramic gasket\\\"}\"}],\"reasoning_content\":\"ceramic gasket in reasoning\"}}}",
    "{\"sequence\":2,\"ts\":2,\"item\":{\"kind\":\"tool_result\",\"payload\":{\"tool_call_id\":\"c1\",\"tool_name\":\"read\",\"content\":\"ceramic gasket in tool output\",\"is_error\":false}}}",
    "{\"sequence\":3,\"ts\":3,\"item\":{\"kind\":\"assistant\",\"payload\":{\"content\":\"Use the ceramic gasket.\",\"tool_calls\":[]}}}",
    "{\"sequence\":4,\"ts\":4,\"item\":{\"kind\":\"assistant\",\"payload\":{\"content\":\"Second ceramic gasket mention.\",\"tool_calls\":[]}}}",
  ]
  @fs.write_text(
    s1_dir + "/openseek_session-s-release.jsonl",
    s1_lines.join("\n") + "\n",
    create_mode=CreateOrTruncate,
  )
  // Session 2: phrase appears ONLY in tool_result and reasoning -> must NOT match.
  let s2_dir = sessions_dir + "/s-tool-only"
  @fs.mkdir(s2_dir, recursive=true)
  let s2_lines = [
    "{\"version\":1,\"id\":\"s-tool-only\",\"system_prompt\":\"\"}", "{\"sequence\":1,\"ts\":1,\"item\":{\"kind\":\"assistant\",\"payload\":{\"content\":\"Done.\",\"tool_calls\":[{\"id\":\"c1\",\"name\":\"sh\",\"arguments\":\"ceramic gasket\"}],\"reasoning_content\":\"ceramic gasket\"}}}",
    "{\"sequence\":2,\"ts\":2,\"item\":{\"kind\":\"tool_result\",\"payload\":{\"tool_call_id\":\"c1\",\"tool_name\":\"sh\",\"content\":\"ceramic gasket\",\"is_error\":false}}}",
  ]
  @fs.write_text(
    s2_dir + "/openseek_session-s-tool-only.jsonl",
    s2_lines.join("\n") + "\n",
    create_mode=CreateOrTruncate,
  )
  // Session 3: JSON-escaped quotes, backslash, newline, and \uXXXX unicode.
  let s3_dir = sessions_dir + "/s-escaped"
  @fs.mkdir(s3_dir, recursive=true)
  let s3_lines = [
    "{\"version\":1,\"id\":\"s-escaped\",\"system_prompt\":\"\"}", "{\"sequence\":1,\"ts\":1,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":\"Path is \\\"C:\\\\work\\\\gasket\\\" and \\u4e2d\\u6587\"}}}",
  ]
  @fs.write_text(
    s3_dir + "/openseek_session-s-escaped.jsonl",
    s3_lines.join("\n") + "\n",
    create_mode=CreateOrTruncate,
  )
  let store : SessionSearchStore = {
    workspace: "/project",
    sessions_dir: @pathx.Path(sessions_dir).resolve(),
    archived: false,
  }
  let res = @async.with_timeout_opt(30_000, () => {
    search_session_bodies(test_provider(), [store], query="ceramic gasket")
  })
  guard res is Some(res) else { fail("session body search timed out") }
  assert_true(res.error is None)
  assert_eq(res.hits.length(), 1)
  assert_eq(res.hits[0].session, "s-release")
  assert_eq(res.hits[0].excerpt.role, Assistant)
  assert_eq(res.hits[0].excerpt.text, "Use the ceramic gasket.")
  assert_eq(
    res.hits[0].excerpt.text[res.hits[0].excerpt.match_start:res.hits[0].excerpt.match_end].to_owned(),
    "ceramic gasket",
  )
  // Escaped quote + backslash search.
  let escaped_res = @async.with_timeout_opt(30_000, () => {
    search_session_bodies(
      test_provider(),
      [store],
      query="\"C:\\work\\gasket\"",
    )
  })
  guard escaped_res is Some(escaped_res) else {
    fail("escaped search timed out")
  }
  assert_true(escaped_res.error is None)
  assert_eq(escaped_res.hits.length(), 1)
  assert_eq(escaped_res.hits[0].session, "s-escaped")
  assert_eq(escaped_res.hits[0].excerpt.role, User)
  // \uXXXX-escaped Unicode search.
  let unicode_res = @async.with_timeout_opt(30_000, () => {
    search_session_bodies(test_provider(), [store], query="中文")
  })
  guard unicode_res is Some(unicode_res) else {
    fail("unicode search timed out")
  }
  assert_true(unicode_res.error is None)
  assert_eq(unicode_res.hits.length(), 1)
  assert_eq(unicode_res.hits[0].session, "s-escaped")
}

///|
async test "SessionSearchService rejects cancelled generations before starting" {
  let service = SessionSearchService::SessionSearchService()
  @async.with_task_group(group => {
    group.spawn_bg(() => service.run())
    ignore(cancel_session_search(service, { generation: 5, }))
    let reply = service.execute(5, () => {
      fail("cancelled generation should not run")
    })
    assert_true(reply.cancelled)
    assert_eq(reply.generation, 5)
    group.return_immediately()
  })
}
