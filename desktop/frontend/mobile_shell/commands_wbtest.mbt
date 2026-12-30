///|
fn[A] sample_action(
  fixtures : Map[String, Json],
  key : String,
  endpoint : Endpoint[A],
) -> A raise {
  let command : Command = @json.from_json(fixtures[key])
  guard command.domain == endpoint.domain &&
    (endpoint.decode)(command.action, command.data) is Some(action) else {
    fail("invalid command fixture " + key)
  }
  action
}

///|
test "native push requires a signed-in host bridge and scoped commands" {
  assert_true(negotiate(["page", "nativePush"]) == [Page])
  assert_true(negotiate(["page", "account", "nativePush"]).contains(NativePush))
  let fixtures = shell_fixtures()
  let device = sample_action(fixtures, "pushDevice", native_push)
  assert_true(
    device.action is Device(Ready(environment="sandbox", token="01ab")),
  )
  assert_true(
    sample_action(fixtures, "openPush", native_push).action
    is Open("/cloud/session/c1"),
  )
  assert_true(
    (native_push.decode)("device", {
      "account": "a",
      "scope": "1",
      "status": "ready",
    })
    is None,
  )
  assert_true(
    (native_push.decode)("open", { "account": "a", "path": "/cloud" }) is None,
  )
}

///|
test "export save results distinguish an unnamed save from cancellation and failure" {
  let cases : Array[(Json, ExportSaveOutcome)] = [
    (
      { "requestId": "r", "status": "saved", "displayName": "chat.html" },
      Saved(display_name=Some("chat.html")),
    ),
    (
      { "requestId": "r", "status": "saved", "displayName": null },
      Saved(display_name=None),
    ),
    ({ "requestId": "r", "status": "saved" }, Saved(display_name=None)),
    ({ "requestId": "r", "status": "cancelled" }, Cancelled),
    (
      { "requestId": "r", "status": "failed", "reason": "disk full" },
      Failed(reason="disk full"),
    ),
  ]
  for (data, outcome) in cases {
    assert_eq(
      (export_save.decode)("saveResult", data),
      Some({ request_id: "r", outcome, }),
    )
  }
  assert_true((export_save.decode)("save", cases[0].0) is None)
  let invalid : Array[Json] = [
    { "status": "saved" },
    { "requestId": "  ", "status": "saved" },
    { "requestId": "r", "status": "unknown" },
    { "requestId": "r", "status": "saved", "displayName": " " },
    { "requestId": "r", "status": "saved", "displayName": 1 },
    { "requestId": "r", "status": "failed" },
    { "requestId": "r", "status": "failed", "reason": " " },
  ]
  for data in invalid {
    assert_true((export_save.decode)("saveResult", data) is None)
  }
}

///|
test "workspace actions carry only the identity needed by the operation" {
  let fixtures = shell_fixtures()
  let open = sample_action(fixtures, "openWorkspace", workspaces)
  assert_eq(open.scope, "7")
  guard open.action is Project(id, OpenConversation(session~)) else {
    fail("missing open action")
  }
  assert_eq(session, "s1")
  assert_eq(ToJson::to_json(id), {
    "account": "account-a",
    "channel": "remote.mac",
    "root": "/lab",
  })
  assert_true(
    sample_action(fixtures, "newWorkspace", workspaces).action
    is Project(target, NewConversation) &&
    target == id,
  )
  assert_true(
    sample_action(fixtures, "moreWorkspace", workspaces).action
    is Project(target, ShowMore) &&
    target == id,
  )
  assert_true(
    sample_action(fixtures, "refreshWorkspace", workspaces).action
    is RefreshDevices(account="account-a"),
  )
}

///|
test "a malformed workspace payload rejects its request without invoking the handler" {
  let fixtures = shell_fixtures()
  guard fixtures["openWorkspace"] is Object(fields) &&
    fields["data"] is Object(target) else {
    fail("missing project")
  }
  let missing = target.copy()
  missing.remove("session")
  let invalid : Array[Json] = [Json::object(missing)]
  for key in ["account", "scope", "channel", "root", "session"] {
    let values : Array[Json] = [null, "", 7]
    for value in values {
      let data = target.copy()
      data[key] = value
      invalid.push(Json::object(data))
    }
  }
  with_shell([Workspaces], (current, replies) => {
    let mut calls = 0
    ignore(
      workspaces.bind((_, finish) => {
        calls += 1
        finish(Completed)
        true
      }),
    )
    for data in invalid {
      let command = fields.copy()
      command["data"] = data
      assert_false(current.dispatch(Json::object(command).stringify()))
      assert_true(
        replies
        is [
          {
            "status": String("rejected"),
            "requestId": String("openWorkspace"),
            ..
          },
        ],
      )
      replies.clear()
    }
    assert_eq(calls, 0)
    assert_true(current.dispatch(fixtures["openWorkspace"].stringify()))
    assert_eq(calls, 1)
  })
}

///|
test "drawer and token commands preserve their owners and dynamic control IDs" {
  let fixtures = shell_fixtures()
  let chat = sample_action(fixtures, "open", cloud_history)
  assert_eq(chat.account, "account-a")
  assert_eq(chat.session, "22222222-2222-4222-8222-222222222222")
  let shortcut = sample_action(fixtures, "openSettings", sidebar)
  let search = sample_action(fixtures, "searchSkills", skills_content)
  assert_eq(search.value, Some("typst"))
  assert_true(
    (skills_content.decode)("query", { "token": "t", "value": 12 }) is None,
  )
  assert_true(shortcut is { account: "account-a", scope: "7", id: "settings", })
  assert_true(
    (sidebar.decode)("newCloud", {
      "account": "account-a",
      "scope": "7",
      "repository": "moonbitlang/core",
    })
    is None,
  )
  assert_true(
    (sidebar.decode)("settings", {
      "account": "account-a",
      "scope": "7",
      "repository": "moonbitlang/core",
    })
    is None,
  )
  for
    (key, endpoint, token, id) in [
      ("selectTab", skills, "skills-1", "installed"),
      ("openDevices", settings_navigation, "nav-1", "remote"),
      ("chooseDark", settings_appearance, "appearance-1", "theme:dark"),
      ("removeDevice", settings_devices, "devices-1", "remove:device-a"),
      ("authorize", settings_mcp, "mcp-1", "authorize"),
      ("export", chat_header, "menu", "export"),
    ] {
    let control = sample_action(fixtures, key, endpoint)
    assert_eq(control.token, token)
    assert_eq(control.id, id)
    assert_true((endpoint.decode)(id, { "token": null }) is None)
  }
  assert_eq(sample_action(fixtures, "jumpToLatest", transcript), "transcript")
  assert_true((transcript.decode)("export", { "token": "transcript" }) is None)
  assert_true(
    sample_action(fixtures, "prepared", hosted_surfaces)
    is Prepared(token="transfer-1", available=true),
  )
  assert_true(
    sample_action(fixtures, "keyboard", hosted_surfaces)
    is Keyboard(token="transfer-1", moving=false, visible=true),
  )
  assert_true(
    (hosted_surfaces.decode)("keyboard", {
      "token": "transfer-1",
      "moving": 0,
      "visible": true,
    })
    is None,
  )
}

///|
test "banner, overview and workspace controls require their published token" {
  for
    (endpoint, id) in [
      (chat_banner, "restore"),
      (overview, "file:a/b"),
      (workspace_panel, "close:1"),
    ] {
    assert_true(
      (endpoint.decode)(id, { "token": "a" })
      is Some({ token: "a", id: action, value: None, }) &&
      action == id,
    )
    assert_true((endpoint.decode)(id, { "token": " " }) is None)
    assert_true((endpoint.decode)(id, {}) is None)
  }
  for id in ["query", "editContent"] {
    assert_true(
      (workspace_panel.decode)(id, { "token": "t", "value": "" })
      is Some({ value: Some(""), .. }),
    )
    assert_true(
      (workspace_panel.decode)(id, { "token": "t", "value": false }) is None,
    )
  }
}

///|
test "inline quote is tokenless but never falls through to opaque edits" {
  let decode = inline_surfaces.decode
  assert_true(decode("quote", { "text": " a " }) is Some(Quote(" a ")))
  assert_true(decode("quote", { "text": " ", "token": "t" }) is None)
  assert_true(decode("quote", { "token": "t" }) is None)
  assert_true(
    decode("select:p", { "token": "t" })
    is Some(Control({ token: "t", id: "select:p", value: None, })),
  )
  assert_true(
    decode("query", { "token": "t", "value": "" })
    is Some(Control({ value: Some(""), .. })),
  )
  assert_true(decode("query", { "token": "t", "value": null }) is None)
  assert_true(decode("close", { "token": " " }) is None)
}

///|
test "composer actions preserve revisions, button intent and picker boundaries" {
  let fixtures = shell_fixtures()
  assert_true(
    sample_action(fixtures, "control", composer).action
    is Draft(
      { revision: 3, .. },
      Control(snapshot="panel-1", id="approval:ask"),
    ),
  )
  let edit = sample_action(fixtures, "edit", composer)
  assert_eq(edit.token, "editor-1")
  assert_true(edit.action is Draft({ text: "你好", revision: 3, }, Edit))
  assert_true(
    sample_action(fixtures, "key", composer).action is Draft(_, Key("Enter")),
  )
  for
    (name, expected) in [
      ("send", "send"),
      ("goal", "setGoal"),
      ("stop", "stop"),
    ] {
    let cmd = sample_action(fixtures, name, composer)
    assert_true(
      cmd.action is Draft({ revision: 3, .. }, Activate(button~, intent~)) &&
      button == name &&
      intent == expected,
    )
  }
  assert_true(
    sample_action(fixtures, "paste", composer).action
    is Paste({ name: "note.txt", mime: "text/plain", base64: "SGk=", }),
  )
  assert_true(
    sample_action(fixtures, "pickFile", composer).action
    is PickFile(batch="b", file={ name: "note.txt", .. }, last=true),
  )
  assert_true(
    sample_action(fixtures, "discardFiles", composer).action
    is DiscardFiles(batch="b"),
  )
  let data : Json = { "token": "editor-1", "text": "ignored", "revision": 1 }
  for action in ["key", "send", "control", "paste", "discardFiles", "unknown"] {
    assert_true((composer.decode)(action, data) is None)
  }
  assert_true(
    (composer.decode)("key", {
      "token": "editor-1",
      "text": "ignored",
      "revision": 1,
      "key": "unknown",
    })
    is None,
  )
  assert_true(
    (composer.decode)("edit", {
      "token": "editor-1",
      "text": "",
      "revision": 1.5,
    })
    is None,
  )
  assert_true(
    (composer.decode)("pickFile", {
      "token": "editor-1",
      "batch": "b",
      "last": true,
      "file": null,
    })
    is Some({ token: "editor-1", action: InvalidPick(batch="b"), }),
  )
}
