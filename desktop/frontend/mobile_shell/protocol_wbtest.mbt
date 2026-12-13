///|
extern "js" fn protocol_fixture() -> String =
  #|() => process.getBuiltinModule('node:fs').readFileSync('mobile_shell/fixtures/protocol.json', 'utf8')

///|
fn shell_fixtures() -> Map[String, Json] raise {
  @json.from_json(@json.parse(protocol_fixture()))
}

///|
test "the production command and result codecs use the shared host fixture" {
  let fixtures = shell_fixtures()
  let open = fixtures["open"]
  let command : Command = @json.from_json(open)
  assert_eq(command.document_id, "doc-a")
  assert_true(command.domain is CloudHistory)
  assert_eq(command.action, "open")
  assert_eq(command.data, {
    "account": "account-a",
    "session": "22222222-2222-4222-8222-222222222222",
  })
  assert_eq(command.result(None), fixtures["accepted"])
  assert_eq(command.result(Some(Completed)), fixtures["completed"])
  assert_eq(command.result(Some(Rejected)), fixtures["rejected"])
  assert_eq(command.result(Some(Failed("offline"))), fixtures["failed"])
  assert_eq(
    hello("doc-a", "https://moonbit365.com/cloud", [Page, Account, CloudHistory]),
    fixtures["hello"],
  )
}

///|
test "every mobile domain has a shared state envelope" {
  let fixtures = shell_fixtures()
  let samples : Array[(String, Domain)] = [
    ("appearance", Appearance),
    ("composer", Composer),
    ("hostedSurfaces", HostedSurfaces),
    ("account", Account),
    ("signedOut", Account),
    ("history", CloudHistory),
    ("emptyHistory", CloudHistory),
    ("workspaces", Workspaces),
    ("sidebar", Sidebar),
    ("skills", Skills),
    ("settingsNavigation", SettingsNavigation),
    ("settingsDevices", SettingsDevices),
    ("settingsMCP", SettingsMCP),
    ("conversation", Presentation),
    ("settingsOverview", Presentation),
    ("chatHeader", ChatHeader),
    ("jump", Transcript),
    ("page", Page),
    ("crashed", Page),
  ]
  for domain in domains {
    assert_true(samples.any(pair => pair.1 == domain), msg=domain.name())
  }
  for (name, domain) in samples {
    guard fixtures[name] is { "data": data, .. } else {
      fail("missing snapshot " + name)
    }
    assert_eq(message("doc-a", "state", domain, data), fixtures[name])
  }
}

///|
fn with_shell(
  capabilities : Array[Domain],
  run : (Session, Array[Json]) -> Unit raise,
) -> Unit raise {
  let previous = session.val
  defer {
    session.val = previous
  }
  let messages : Array[Json] = []
  let current = Session::new("doc-a", capabilities, msg => messages.push(msg))
  session.val = Some(current)
  run(current, messages)
}

///|
test "malformed and foreign commands never reach a bound action or produce a reply" {
  let fixtures = shell_fixtures()
  guard fixtures["open"] is Object(fields) else { fail("missing open") }
  let invalid : Array[(String, Json)] = [
    ("version", 1),
    ("type", "state"),
    ("documentId", "doc-b"),
    ("requestId", ""),
    ("domain", "unknown"),
    ("action", ""),
    ("data", null),
  ]
  with_shell([CloudHistory], (current, replies) => {
    let mut invoked = false
    ignore(
      bind(CloudHistory, (_, _) => {
        invoked = true
        false
      }),
    )
    assert_false(current.dispatch("{"))
    for (key, value) in invalid {
      let command = fields.copy()
      command[key] = value
      assert_false(current.dispatch(Json::object(command).stringify()), msg=key)
    }
    assert_false(invoked)
    assert_true(replies.is_empty())
  })
}

///|
test "an in-flight duplicate cannot settle the original request" {
  let fixtures = shell_fixtures()
  let open = fixtures["open"].stringify()
  with_shell([CloudHistory], (current, replies) => {
    let mut complete : ((Outcome) -> Unit)? = None
    ignore(
      bind(CloudHistory, (_, done) => {
        complete = Some(done)
        true
      }),
    )
    assert_true(current.dispatch(open))
    assert_false(current.dispatch(open))
    assert_eq(replies, [fixtures["accepted"]])
    guard complete is Some(done) else { fail("command was not dispatched") }
    done(Completed)
    done(Rejected)
    assert_eq(replies, [fixtures["accepted"], fixtures["completed"]])
  })
}

///|
test "only admitted commands report acceptance before synchronous completion" {
  let fixtures = shell_fixtures()
  let open = fixtures["open"].stringify()
  with_shell([CloudHistory], (current, replies) => {
    let stop = bind(CloudHistory, (_, done) => {
      done(Failed("offline"))
      done(Completed)
      true
    })
    assert_true(current.dispatch(open))
    assert_eq(replies, [fixtures["accepted"], fixtures["failed"]])
    stop()
    replies.clear()
    ignore(
      bind(CloudHistory, (_, done) => {
        done(Completed)
        false
      }),
    )
    assert_false(current.dispatch(open))
    assert_eq(replies, [fixtures["rejected"]])
  })
}

///|
test "only negotiated domains publish, and only state snapshots coalesce" {
  let fixtures = shell_fixtures()
  guard fixtures["sidebar"] is { "data": catalog, .. } else {
    fail("missing sidebar")
  }
  let opened : Json = {
    "event": "open",
    "account": "account-a",
    "scope": "scope-a",
  }
  with_shell([Sidebar], (_, messages) => {
    state(Sidebar, catalog)
    state(Sidebar, catalog)
    event(Sidebar, opened)
    event(Sidebar, opened)
    state(Appearance, Json::null())
    event(Appearance, opened)
    assert_eq(messages, [
      fixtures["sidebar"],
      fixtures["openSidebar"],
      fixtures["openSidebar"],
    ])
  })
}

///|
test "retirement rejects pending work once and silences late callbacks" {
  let fixtures = shell_fixtures()
  let open = fixtures["open"].stringify()
  with_shell([CloudHistory], (current, messages) => {
    let mut finish : ((Outcome) -> Unit)? = None
    ignore(
      bind(CloudHistory, (_, done) => {
        finish = Some(done)
        true
      }),
    )
    assert_true(current.dispatch(open))
    retire()
    retire()
    guard finish is Some(done) else { fail("command was not dispatched") }
    done(Completed)
    assert_false(current.dispatch(open))
    state(CloudHistory, Json::null())
    event(CloudHistory, {})
    assert_eq(messages, [fixtures["accepted"], fixtures["rejected"]])
  })
}

///|
test "changing account replaces the controls even on the same conversation surface" {
  let previous = session.val
  let previous_layer = foreground.val
  defer {
    session.val = previous
    foreground.val = previous_layer
  }
  let current = Session::new("doc", [Presentation, ChatHeader], _ => ())
  session.val = Some(current)
  foreground.val = None
  let stop = bind_controls(ChatHeader, (_, _, _) => false, on_visibility=visible => {
    if visible {
      state(ChatHeader, { "token": "export" })
    }
  })
  defer stop()
  present("none", None, 1, transcript_visible=true)
  let first = presentation_id().unwrap()
  present("none", None, 1, transcript_visible=false)
  assert_eq(presentation_id(), Some(first))
  present("none", None, 2, transcript_visible=true)
  let next = presentation_id().unwrap()
  assert_true(first != next)
  assert_eq(current.snapshots[Presentation], {
    "kind": "none",
    "presentationId": next,
    "accountScope": "2",
  })
  assert_eq(current.snapshots[ChatHeader], {
    "token": "export",
    "presentationId": next,
  })
}
