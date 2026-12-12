///|
extern "js" fn protocol_fixture() -> String =
  #|() => process.getBuiltinModule('node:fs').readFileSync('mobile_shell/fixtures/protocol.json', 'utf8')

///|
test "the production command and result codecs use the shared host fixture" {
  let raw = protocol_fixture()
  let fixtures : Map[String, Json] = @json.from_json(@json.parse(raw))
  let open = fixtures["open"]
  let command : Command = @json.from_json(open)
  assert_eq(command.document_id, "doc-a")
  assert_true(command.domain is CloudHistory)
  assert_eq(command.result(None), fixtures["accepted"])
  assert_eq(command.result(Some(Completed)), fixtures["completed"])
  assert_eq(command.result(Some(Rejected)), fixtures["rejected"])
  assert_eq(
    hello("doc-a", "https://moonbit365.com/cloud", [Page, Account, CloudHistory]),
    fixtures["hello"],
  )
  for
    (name, domain) in [
      ("appearance", Appearance),
      ("composer", Composer),
      ("hostedSurfaces", HostedSurfaces),
      ("account", Account),
      ("signedOut", Account),
      ("history", CloudHistory),
      ("emptyHistory", CloudHistory),
      ("workspaces", Workspaces),
      ("conversation", Presentation),
      ("settingsOverview", Presentation),
      ("chatHeader", ChatHeader),
      ("jump", Transcript),
      ("page", Page),
      ("crashed", Page),
    ] {
    guard fixtures[name] is { "data": data, .. } else {
      fail("missing snapshot")
    }
    assert_eq(message("doc-a", "state", domain, data), fixtures[name])
  }
  let replies : Array[Json] = []
  let current = Session::new("doc-a", [CloudHistory], reply => {
    replies.push(reply)
  })
  let mut complete : ((Outcome) -> Unit)? = None
  current.bindings[CloudHistory] = {
    on_visibility: None,
    perform: (_, done) => {
      complete = Some(done)
      true
    },
  }
  assert_false(
    current.dispatch(open.stringify().replace(old="doc-a", new="doc-b")),
  )
  assert_true(replies.is_empty())
  assert_true(current.dispatch(open.stringify()))
  assert_false(current.dispatch(open.stringify()))
  assert_eq(replies, [fixtures["accepted"]])
  if complete is Some(done) {
    done(Completed)
    done(Rejected)
  }
  assert_eq(replies, [fixtures["accepted"], fixtures["completed"]])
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
