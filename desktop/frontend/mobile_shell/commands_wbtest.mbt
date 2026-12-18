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
  assert_true(
    shortcut
    is { account: "account-a", scope: "7", id: "settings", repository: None, },
  )
  assert_true(
    (sidebar.decode)("newCloud", {
      "account": "account-a",
      "scope": "7",
      "repository": "moonbitlang/core",
    })
    is Some(
      {
        account: "account-a",
        scope: "7",
        id: "newCloud",
        repository: Some("moonbitlang/core"),
      },
    ),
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
