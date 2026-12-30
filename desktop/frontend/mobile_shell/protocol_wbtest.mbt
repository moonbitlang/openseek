///|
// language = javascript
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
let phase_d_domains : Array[(Domain, String, String)] = [
  (ChatBanner, "chatBanner", "none"),
  (Overview, "overview", "overview"),
  (WorkspacePanel, "workspacePanel", "workspacePanel"),
  (InlineSurfaces, "inlineSurfaces", "inlineSurfaces"),
]

///|
test "each Phase D surface requires only presentation and follows its foreground" {
  for (domain, wire, kind) in phase_d_domains {
    assert_eq(domain.name(), wire)
    assert_true(negotiate([wire]).is_empty())
    let accepted = negotiate([wire, "presentation"])
    assert_true(accepted == [Presentation, domain])
    assert_true(domain.initially_empty() && domain.presentation_scoped())
    with_shell(accepted, (_, messages) => {
      for
        layer in [
          "none", "overview", "workspacePanel", "inlineSurfaces", "web", "settings",
        ] {
        present(layer, None, 1, transcript_visible=false)
        guard foreground.val is Some(current) else { fail("missing layer") }
        assert_eq(
          current.visible(domain),
          layer == kind || (domain == InlineSurfaces && layer == "none"),
          msg=wire + ":" + layer,
        )
        if current.visible(domain) {
          state(domain, { "token": "token" })
          assert_true(
            messages.last()
            is Some(
              {
                "domain": String(name),
                "data": {
                  "token": String("token"),
                  "presentationId": String(id),
                  ..
                },
                ..
              },
            ) &&
            name == wire &&
            id == current.id,
          )
        }
      }
    })
  }
}

///|
test "document toolbar is optional and scoped to the displayed file" {
  assert_true(negotiate(["documentToolbar"]).is_empty())
  with_shell(negotiate(["presentation"]), (_, _) => {
    assert_false(owns(DocumentToolbar))
  })
  with_shell(negotiate(["documentToolbar", "presentation"]), (_, _) => {
    assert_true(owns(DocumentToolbar))
    for
      (kind, page, visible) in [
        ("none", None, true),
        ("workspacePanel", Some("file"), true),
        ("workspacePanel", Some("diff"), true),
        ("workspacePanel", Some("jobs"), false),
        ("web", None, false),
      ] {
      present(kind, page, 1, transcript_visible=false)
      assert_eq(foreground.val.unwrap().visible(DocumentToolbar), visible)
    }
  })
  let fixtures = shell_fixtures()
  let command : Command = @json.from_json(fixtures["findDocumentText"])
  assert_true(command.domain == document_toolbar.domain)
  assert_true(
    (document_toolbar.decode)(command.action, command.data)
    is Some({ token: "toolbar-1", id: "query", value: Some("Second"), }),
  )
}

///|
test "transcriptOnly requires the full native UI without optional effects or document controls" {
  let required = domains.filter(d => {
    !(d
    is (HostedSurfaces
    | ExportSave
    | ComposerPickers
    | NativePush
    | DocumentToolbar
    | TranscriptOnly))
  })
  fn accepted(offer : Array[Domain]) -> Array[Domain] {
    negotiate(FixedArray::makei(offer.length(), i => offer[i].name()))
  }
  assert_eq(TranscriptOnly.name(), "transcriptOnly")
  assert_false(accepted(required).contains(TranscriptOnly))
  let complete = required + [TranscriptOnly]
  assert_true(accepted(complete) == complete)
  for domain in required {
    let partial = complete.filter(d => d != domain)
    assert_false(accepted(partial).contains(TranscriptOnly), msg=domain.name())
  }
}

///|
test "terminal is not a mobile domain" {
  assert_false(domains.any(domain => domain.name() == "terminal"))
  assert_true(negotiate(["presentation", "terminal"]) == [Presentation])
}

///|
test "the shared examples cover the pre-Phase D state domains" {
  let fixtures = shell_fixtures()
  let covered : Set[String] = Set([])
  let scoped : Set[String] = Set([])
  for key, sample in fixtures {
    guard sample is { "type": String("state"), .. } else { continue }
    guard sample
      is {
        "domain": String(name),
        "version": version,
        "documentId": String("doc-a"),
        "data": _,
        ..
      } &&
      version == Json::number(2) else {
      fail("invalid state example " + key)
    }
    covered.insert(name)
    if sample is { "data": { "presentationId": String(_), .. }, .. } {
      scoped.insert(name)
    }
  }
  // Command-only capabilities and rendering modes have no state schema.
  let state_domains = domains.filter(domain => {
    !(domain is (ExportSave | ComposerPickers | TranscriptOnly)) &&
    !phase_d_domains.any(entry => entry.0 == domain)
  })
  for domain in state_domains {
    assert_true(covered.contains(domain.name()), msg=domain.name())
    assert_eq(
      scoped.contains(domain.name()),
      domain == Presentation || domain.presentation_scoped(),
      msg=domain.name(),
    )
  }
  assert_eq(covered.length(), state_domains.length())
}

///|
test "export save results require presentation and transfers but not an active overlay" {
  let negotiated = negotiate(["exportSave", "transfers", "presentation"])
  assert_true(negotiated == [Presentation, Transfers, ExportSave])
  assert_false(negotiate(["exportSave", "transfers"]).contains(ExportSave))
  assert_false(negotiate(["exportSave", "presentation"]).contains(ExportSave))
  assert_true(ExportSave.initially_empty())
  assert_false(ExportSave.presentation_scoped())
  with_shell(negotiated, (current, replies) => {
    assert_eq(current_document_id(), Some("doc-a"))
    ignore(
      export_save.bind((_, done) => {
        done(Completed)
        true
      }),
    )
    fn result(document : String) -> String {
      let command : Json = {
        "version": 2,
        "type": "command",
        "documentId": document,
        "requestId": "command",
        "domain": "exportSave",
        "action": "saveResult",
        "data": { "requestId": "save", "status": "cancelled" },
      }
      command.stringify()
    }
    assert_false(current.dispatch(result("doc-b")))
    assert_true(current.dispatch(result("doc-a")))
    assert_true(
      replies is [{ "status": "accepted", .. }, { "status": "completed", .. }],
    )
    retire()
    assert_true(current_document_id() is None)
    assert_false(allows(ExportSave))
    assert_false(current.dispatch(result("doc-a")))
  })
}

///|
test "negotiation is independent of offer order and checks all prerequisites" {
  let all = FixedArray::makei(domains.length(), i => {
    domains[domains.length() - 1 - i].name()
  })
  assert_true(negotiate(all) == domains)
  for spec in registry {
    for missing in spec.requires {
      let partial = domains.filter(d => d != missing)
      let offer = FixedArray::makei(partial.length(), i => partial[i].name())
      assert_false(negotiate(offer).contains(spec.domain), msg=spec.wire)
    }
  }
  assert_true(
    negotiate(["composerControls", "presentation", "unknown", "presentation"]) ==
    [Presentation],
  )
  assert_true(
    negotiate(["presentation", "composer"]) == [Presentation, Composer],
  )
  assert_true(
    negotiate(["presentation", "settingsNavigation", "settingsMCP"]) ==
    [Presentation, SettingsNavigation, SettingsMCP],
  )
  assert_true(
    negotiate(["presentation", "transcript", "hostedSurfaces"]) ==
    [Presentation, Transcript, HostedSurfaces],
  )
}

///|
fn with_shell(
  capabilities : Array[Domain],
  run : (Session, Array[Json]) -> Unit raise,
  post~ : (Json) -> Bool = _ => true,
) -> Unit raise {
  let previous = session.val
  let previous_layer = foreground.val
  defer {
    session.val = previous
    foreground.val = previous_layer
  }
  let messages : Array[Json] = []
  let current = Session::new("doc-a", capabilities, msg => {
    guard post(msg) else { return false }
    messages.push(msg)
    true
  })
  session.val = Some(current)
  foreground.val = None
  defer current.stop_retry()
  run(current, messages)
}

///|
test "recovery restores owners before their latest controls, including image baselines" {
  let mut online = false
  with_shell(
    [Account, Presentation, Composer, ComposerControls],
    (current, messages) => {
      state(Account, { "id": "A" })
      state(Presentation, { "presentationId": "p" })
      state(Composer, { "token": "draft", "covered": false })
      fn panel(token : String) -> Json {
        { "token": token, "editorToken": "draft", "images": ["url"] }
      }
      state(ComposerControls, panel("old"))
      state(ComposerControls, panel("latest"))
      assert_eq(current.undelivered.length(), 4)
      online = true
      retry_states()
      assert_eq(messages, [
        message("doc-a", "state", Account, { "id": "A" }),
        message("doc-a", "state", Presentation, { "presentationId": "p" }),
        message("doc-a", "state", Composer, {
          "token": "draft",
          "covered": false,
        }),
        message("doc-a", "state", ComposerControls, panel("latest")),
      ])
      state(ComposerControls, panel("delta"))
      assert_true(messages[4] is { "data": { "images": Null, .. }, .. })
      online = false
      state(ComposerControls, panel("lost"))
      online = true
      retry_states()
      assert_eq(
        messages[5],
        message("doc-a", "state", ComposerControls, panel("lost")),
      )
      assert_true(
        current.undelivered.is_empty() && current.cancel_retry is None,
      )
    },
    post=_ => online,
  )
}

///|
test "a lost composer hide survives navigation between settings pages" {
  let mut online = true
  with_shell(
    [Presentation, Composer],
    (_, messages) => {
      present("none", None, 1, transcript_visible=true)
      let stop = composer.bind((_, _) => false, on_visibility=visible => {
        state(Composer, { "covered": !visible })
      })
      defer stop()
      online = false
      present("settings", Some("overview"), 1, transcript_visible=false)
      present("settings", Some("general"), 1, transcript_visible=false)
      online = true
      retry_states()
      assert_eq(messages.filter(msg => msg is { "domain": "composer", .. }), [
        message("doc-a", "state", Composer, { "covered": false }),
        message("doc-a", "state", Composer, { "covered": true }),
      ])
    },
    post=msg => online || !(msg is { "domain": "composer", .. }),
  )
}

///|
test "switching accounts while covered clears the editor without replaying the old draft" {
  let mut online = false
  with_shell(
    [Presentation, Composer],
    (_, messages) => {
      present("settings", Some("overview"), 1, transcript_visible=false)
      state(Composer, { "token": "old", "text": "private", "covered": true })
      present("settings", Some("overview"), 2, transcript_visible=false)
      online = true
      retry_states()
      assert_eq(messages.filter(msg => msg is { "domain": "composer", .. }), [
        message("doc-a", "state", Composer, Json::null()),
      ])
    },
    post=_ => online,
  )
}

///|
test "pending controls cannot outlive the editor, presentation or document" {
  let mut online = false
  with_shell(
    [Presentation, ChatHeader, Composer, ComposerControls, Sidebar],
    (current, messages) => {
      present("none", None, 1, transcript_visible=true)
      state(ChatHeader, { "token": "old" })
      state(Sidebar, { "scope": "1" })
      state(ComposerControls, { "editorToken": "draft" })
      state(Composer, { "token": "next", "covered": false })
      assert_false(current.undelivered.contains(ComposerControls))
      present("settings", Some("remote"), 2, transcript_visible=false)
      online = true
      retry_states()
      assert_eq(messages.length(), 1)
      assert_true(messages[0] is { "data": { "accountScope": "2", .. }, .. })
      online = false
      state(ChatHeader, { "token": "lost" })
      retire()
      online = true
      retry_states()
      assert_true(
        current.undelivered.is_empty() && current.cancel_retry is None,
      )
      assert_eq(messages.length(), 1)
    },
    post=_ => online,
  )
}

///|
test "a failed clear supersedes older messages and resumes after the bounded retry budget" {
  let mut online = false
  with_shell(
    [Page, ChatHeader],
    (current, messages) => {
      state(ChatHeader, { "token": "old" })
      state(ChatHeader, Json::null())
      for _ in retry_delays_ms {
        let cancel = current.cancel_retry.unwrap()
        cancel()
        current.cancel_retry = None
        current.retry_pending()
      }
      assert_true(current.cancel_retry is None)
      assert_true(messages.is_empty())
      online = true
      state(Page, { "state": "chat" })
      assert_true(current.undelivered.is_empty())
      assert_eq(messages.filter(msg => msg is { "domain": "chatHeader", .. }), [
        message("doc-a", "state", ChatHeader, Json::null()),
      ])
    },
    post=_ => online,
  )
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
      cloud_history.bind((_, _) => {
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
      cloud_history.bind((_, done) => {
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
    let stop = cloud_history.bind((_, done) => {
      done(Failed("offline"))
      done(Completed)
      true
    })
    assert_true(current.dispatch(open))
    assert_eq(replies, [fixtures["accepted"], fixtures["failed"]])
    stop()
    replies.clear()
    ignore(
      cloud_history.bind((_, done) => {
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
  let opened : Json = { "event": "open", "account": "account-a", "scope": "7" }
  assert_true(event(Sidebar, opened) is Unavailable)
  with_shell([Sidebar], (_, messages) => {
    state(Sidebar, catalog)
    state(Sidebar, catalog)
    assert_true(event(Sidebar, opened) is Posted)
    assert_true(event(Sidebar, opened) is Posted)
    state(Appearance, Json::null())
    assert_true(event(Appearance, opened) is Unavailable)
    assert_eq(messages, [
      fixtures["sidebar"],
      fixtures["openSidebar"],
      fixtures["openSidebar"],
    ])
  })
}

///|
test "a failed sign-out notification retries once on the active account channel" {
  let mut attempts = 0
  with_shell(
    [Account],
    (_, messages) => {
      notify_signed_out()
      assert_eq(messages, [
        message("doc-a", "event", Account, { "event": "signedOut" }),
      ])
      retire()
      notify_signed_out()
      assert_eq(attempts, 2)
    },
    post=_ => {
      attempts += 1
      attempts == 2
    },
  )
}

///|
test "only delivered snapshots coalesce and one-shot events never retry" {
  let mut online = true
  let mut first = true
  let mut events = 0
  with_shell(
    [Sidebar],
    (_, messages) => {
      state(Sidebar, { "scope": "first" })
      assert_eq(messages, [
        message("doc-a", "state", Sidebar, { "scope": "first" }),
      ])
      online = false
      assert_true(event(Sidebar, { "event": "open" }) is Failed)
      assert_eq(events, 1)
      state(Sidebar, Json::null())
      online = true
      state(Sidebar, Json::null())
      state(Sidebar, Json::null())
      assert_eq(messages, [
        message("doc-a", "state", Sidebar, { "scope": "first" }),
        message("doc-a", "state", Sidebar, Json::null()),
      ])
    },
    post=body => {
      if first {
        first = false
        return false
      }
      if body is { "type": "event", .. } {
        events += 1
      }
      online
    },
  )
}

///|
test "lost acceptance and first terminal post do not replay the action" {
  let fixtures = shell_fixtures()
  let mut attempts = 0
  let mut actions = 0
  with_shell(
    [CloudHistory],
    (current, messages) => {
      ignore(
        cloud_history.bind((_, done) => {
          actions += 1
          done(Completed)
          true
        }),
      )
      assert_true(current.dispatch(fixtures["open"].stringify()))
      assert_eq(actions, 1)
      assert_eq(messages, [fixtures["completed"]])
    },
    post=body => {
      if body == fixtures["accepted"] {
        return false
      }
      attempts += 1
      attempts > 1
    },
  )
}

///|
test "a broken return channel releases synchronous and asynchronous requests" {
  let fixtures = shell_fixtures()
  let open = fixtures["open"].stringify()
  let mut online = false
  with_shell(
    [CloudHistory],
    (current, messages) => {
      let stop = cloud_history.bind((_, done) => {
        done(Completed)
        true
      })
      assert_false(current.dispatch(open))
      stop()
      let completions : Array[(Outcome) -> Unit] = []
      ignore(
        cloud_history.bind((_, done) => {
          completions.push(done)
          true
        }),
      )
      assert_true(current.dispatch(open))
      completions[0](Completed)
      assert_true(messages.is_empty())
      // A late callback cannot settle a new request reusing the released ID.
      online = true
      assert_true(current.dispatch(open))
      completions[0](Rejected)
      completions[1](Completed)
      assert_eq(messages, [fixtures["accepted"], fixtures["completed"]])
    },
    post=_ => online,
  )
}

///|
test "retirement rejects pending work once and silences late callbacks" {
  let fixtures = shell_fixtures()
  let open = fixtures["open"].stringify()
  with_shell([CloudHistory], (current, messages) => {
    let mut finish : ((Outcome) -> Unit)? = None
    ignore(
      cloud_history.bind((_, done) => {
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
    assert_true(event(CloudHistory, {}) is Unavailable)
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
  let current = Session::new("doc", [Presentation, ChatHeader], _ => true)
  session.val = Some(current)
  foreground.val = None
  let stop = chat_header.bind((_, _) => false, on_visibility=visible => {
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
