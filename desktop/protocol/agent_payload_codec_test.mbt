///|
test "agent start preserves all engine settings" {
  let payload : @protocol.StartPayload = @json.from_json({
    "task": "inspect",
    "images": [],
    "submission_id": "submission-1",
    "model": "deepseek-v4-pro",
    "thinking": "max",
    "reasoning_effort": "medium",
    "approval": "review",
    "system_prompt": "  Custom instructions\n中文\n",
    "max_steps": 42,
    "session": "session-1",
    "workspace": "/work/project",
    "future_field": true,
  })
  assert_eq(payload.thinking, Some(ThinkingMax))
  assert_eq(payload.reasoning_effort, Some("medium"))
  assert_eq(payload.approval, Some(ApprovalReview))
  assert_eq(payload.system_prompt, Some("  Custom instructions\n中文\n"))
  @debug.assert_eq(payload.to_json(), {
    "task": "inspect",
    "images": [],
    "submission_id": "submission-1",
    "model": "deepseek-v4-pro",
    "thinking": "max",
    "reasoning_effort": "medium",
    "approval": "review",
    "system_prompt": "  Custom instructions\n中文\n",
    "max_steps": 42,
    "session": "session-1",
    "workspace": "/work/project",
  })
}

///|
test "system prompt distinguishes omission from empty text" {
  let cases : Array[Json] = [
    { "task": "inspect", "images": [], "session": "s", "workspace": "/project" },
    {
      "task": "inspect",
      "images": [],
      "session": "s",
      "workspace": "/project",
      "system_prompt": "",
    },
  ]
  for json in cases {
    let payload : @protocol.StartPayload = @json.from_json(json)
    assert_true(payload.to_json() == json)
  }
  let malformed : @protocol.StartPayload? = Some(
    @json.from_json({
      "task": "inspect",
      "images": [],
      "session": "s",
      "workspace": "/project",
      "system_prompt": false,
    }),
  ) catch {
    _ => None
  }
  assert_true(malformed is None)
}

///|
test "queue payloads expose only valid operation-specific data" {
  let add : @protocol.QueuePayload = @json.from_json({
    "action": "add",
    "id": "queue-1",
    "text": "first",
    "images": [],
    "run_id": "run-1",
  })
  assert_true(add.action is QueueAdd(id="queue-1", text="first", images=[]))
  @debug.assert_eq(add.to_json(), {
    "action": "add",
    "id": "queue-1",
    "text": "first",
    "images": [],
    "run_id": "run-1",
  })

  let withdraw : @protocol.QueuePayload = @json.from_json({
    "action": "withdraw",
    "id": "queue-1",
    "run_id": "run-1",
  })
  assert_true(withdraw.action is QueueWithdraw(id="queue-1"))
  @debug.assert_eq(withdraw.to_json(), {
    "action": "withdraw",
    "id": "queue-1",
    "run_id": "run-1",
  })

  let missing_text : @protocol.QueuePayload? = Some(
    @json.from_json({ "action": "edit", "id": "queue-1", "run_id": "run-1" }),
  ) catch {
    _ => None
  }
  let missing_run : @protocol.QueuePayload? = Some(
    @json.from_json({ "action": "steer", "id": "queue-1" }),
  ) catch {
    _ => None
  }
  assert_true(missing_text is None)
  assert_true(missing_run is None)
}

///|
test "OpenSeek thinking values round-trip through their closed codec" {
  let off : @protocol.Thinking = @json.from_json(Json("no"))
  let low : @protocol.Thinking = @json.from_json(Json("low"))
  let high : @protocol.Thinking = @json.from_json(Json("high"))
  let max : @protocol.Thinking = @json.from_json(Json("max"))
  assert_eq(off, ThinkingOff)
  assert_eq(low, ThinkingLow)
  assert_eq(high, ThinkingHigh)
  assert_eq(max, ThinkingMax)
  @debug.assert_eq(off.to_json(), Json("no"))
  @debug.assert_eq(low.to_json(), Json("low"))
  @debug.assert_eq(high.to_json(), Json("high"))
  @debug.assert_eq(max.to_json(), Json("max"))
}

///|
test "agent payload optional fields accept null and encode absence by omission" {
  let compact : @protocol.SessionCommandSettings = @json.from_json({
    "session": "session-1",
    "model": null,
    "thinking": null,
    "approval": null,
    "max_steps": null,
    "workspace": "/project",
  })
  @debug.assert_eq(compact.to_json(), {
    "session": "session-1",
    "workspace": "/project",
  })
}

///|
test "engine starts and commands require an explicit workspace" {
  let cases : Array[Json] = [
    { "session": "s", "task": "x", "images": [] },
    { "session": "s", "task": "x", "images": [], "workspace": null },
  ]
  for value in cases {
    let start : @protocol.StartPayload? = Some(@json.from_json(value)) catch {
      _ => None
    }
    let settings : @protocol.SessionCommandSettings? = Some(
      @json.from_json(value),
    ) catch {
      _ => None
    }
    assert_true(start is None)
    assert_true(settings is None)
  }
}

///|
test "agent payload codecs reject malformed known and missing required fields" {
  let malformed_thinking : @protocol.StartPayload? = Some(
    @json.from_json({
      "task": "inspect",
      "images": [],
      "session": "session-1",
      "workspace": "/project",
      "thinking": 7,
    }),
  ) catch {
    _ => None
  }
  assert_true(malformed_thinking is None)
  let missing_session : @protocol.SessionCommandSettings? = Some(
    @json.from_json({ "thinking": "high", "workspace": "/project" }),
  ) catch {
    _ => None
  }
  assert_true(missing_session is None)
}

///|
test "agent payload codecs reject unsupported thinking values uniformly" {
  let start : @protocol.StartPayload? = Some(
    @json.from_json({
      "task": "inspect",
      "images": [],
      "session": "session-1",
      "workspace": "/project",
      "thinking": "invalid",
    }),
  ) catch {
    _ => None
  }
  assert_true(start is None)
  let compact : @protocol.SessionCommandSettings? = Some(
    @json.from_json({
      "session": "session-1",
      "workspace": "/project",
      "thinking": "invalid",
    }),
  ) catch {
    _ => None
  }
  assert_true(compact is None)
  let padded : @protocol.StartPayload? = Some(
    @json.from_json({
      "task": "inspect",
      "images": [],
      "session": "session-1",
      "workspace": "/project",
      "thinking": " high ",
    }),
  ) catch {
    _ => None
  }
  assert_true(padded is None)
}

///|
/// Both fields that make an approval a decision are required, and neither has
/// a defensible default: an id-less approval answers no particular question,
/// and an `allow`-less one did not decide. Reading either as absent would
/// settle a permission prompt on a guess.
test "an approval payload requires the fields that make it a decision" {
  let missing_id : @protocol.ApprovalPayload? = Some(
    @json.from_json({ "allow": true }),
  ) catch {
    _ => None
  }
  assert_true(missing_id is None)
  let missing_allow : @protocol.ApprovalPayload? = Some(
    @json.from_json({ "id": "ap-1" }),
  ) catch {
    _ => None
  }
  assert_true(missing_allow is None)
  // Explicit null is not a decision either — it is the same absence spelled
  // out, and the optional-field helpers are the only ones that accept it.
  let null_allow : @protocol.ApprovalPayload? = Some(
    @json.from_json({ "id": "ap-1", "allow": null }),
  ) catch {
    _ => None
  }
  assert_true(null_allow is None)
  let malformed_allow : @protocol.ApprovalPayload? = Some(
    @json.from_json({ "id": "ap-1", "allow": "yes" }),
  ) catch {
    _ => None
  }
  assert_true(malformed_allow is None)
}

///|
/// `run_id` fences the same race a steer's does — a decision taken slowly must
/// not settle a question in a later run — and a caller that does not know the
/// run simply does not fence. Missing and null are the same thing, and the
/// encoder omits it rather than writing a null.
test "an approval payload's run fence is optional and omitted when absent" {
  let unfenced : @protocol.ApprovalPayload = @json.from_json({
    "id": "ap-1",
    "allow": true,
    "run_id": null,
  })
  assert_true(unfenced.run_id is None)
  @debug.assert_eq(unfenced.to_json(), { "id": "ap-1", "allow": true })
  let fenced : @protocol.ApprovalPayload = @json.from_json({
    "id": "ap-1",
    "allow": false,
    "run_id": "r-7",
  })
  @debug.assert_eq(fenced.to_json(), {
    "id": "ap-1",
    "allow": false,
    "run_id": "r-7",
  })
  // Unknown fields are ignored, like every other payload here, so a newer
  // client can add one without breaking this host.
  let extra : @protocol.ApprovalPayload = @json.from_json({
    "id": "ap-1",
    "allow": true,
    "why": "because",
  })
  assert_eq(extra.id, "ap-1")
}

///|
/// `delivered` is the whole of the reply. A client that read a missing field
/// as `false` would retire a prompt whose question is still waiting.
test "an approval reply requires its one field" {
  let missing : @protocol.ApprovalReply? = Some(@json.from_json({})) catch {
    _ => None
  }
  assert_true(missing is None)
  let reply : @protocol.ApprovalReply = @json.from_json({ "delivered": true })
  assert_true(reply.delivered)
  @debug.assert_eq(reply.to_json(), { "delivered": true })
}

///|
/// Every section of the runs snapshot is required. Desktop ships its frontend
/// and host together, so an absent section is drift in the current host — and
/// reading it as empty loses live state silently: a tool left waiting on an
/// approval with no card to answer it, and no deadline behind the question.
test "the runs snapshot requires each of its sections" {
  for missing in ["runs", "settled", "approvals", "approval_generation"] {
    let fields : Map[String, Json] = {
      "approval_generation": 0,
      "runs": Json(([] : Array[Json])),
      "settled": Json(([] : Array[Json])),
      "approvals": Json(([] : Array[Json])),
    }
    fields.remove(missing)
    let decoded : @protocol.RunsReply? = Some(@json.from_json(Json(fields))) catch {
      _ => None
    }
    if decoded is Some(_) {
      fail("a snapshot without \{missing} decoded")
    }
  }
  // An empty section is an empty array, which is what a host with nothing in
  // flight sends.
  let empty : @protocol.RunsReply = @json.from_json({
    "approval_generation": 0,
    "runs": [],
    "settled": [],
    "approvals": [],
  })
  assert_eq(empty.approvals.length(), 0)
}

///|
test "agent events carry the engine submission id without a wrapper" {
  let json : Json = {
    "run_id": "run-1",
    "session": "session-1",
    "event": {
      "event": "steer_applied",
      "kind": "prompt",
      "content": "same text",
      "submission_id": "steer-1",
    },
  }
  let payload : @protocol.AgentEventPayload = @json.from_json(json)
  assert_true(payload.event is SteerApplied(submission_id=Some("steer-1"), ..))
  @debug.assert_eq(payload.to_json(), json)
  let between : @protocol.AgentEventPayload = @json.from_json({
    "session": "session-1",
    "run_id": null,
    "event": {
      "event": "steer_dropped",
      "content": "late",
      "submission_id": "steer-2",
    },
    "extra": true,
  })
  assert_true(between.run_id is None)
  @debug.assert_eq(between.to_json(), {
    "session": "session-1",
    "event": {
      "event": "steer_dropped",
      "content": "late",
      "submission_id": "steer-2",
    },
  })
  let invalids : Array[Json] = [
    { "session": "session-1" },
    { "session": "session-1", "event": null },
    { "session": "session-1", "event": { "event": "unknown" } },
    { "session": "session-1", "event": { "event": "tool_result" } },
    { "session": null, "event": { "event": "max_steps_exhausted" } },
    {
      "session": "session-1",
      "run_id": 7,
      "event": { "event": "max_steps_exhausted" },
    },
  ]
  for invalid in invalids {
    let decoded : @protocol.AgentEventPayload? = Some(@json.from_json(invalid)) catch {
      _ => None
    }
    assert_true(decoded is None)
  }
}

///|
test "start and steer require a typed image array" {
  for images in [null, Json("image"), Json([Json(1)])] {
    let start : @protocol.StartPayload? = Some(
      @json.from_json({
        "task": "",
        "session": "session",
        "workspace": "/project",
        "images": images,
      }),
    ) catch {
      _ => None
    }
    let steer : @protocol.SteerPayload? = Some(
      @json.from_json({ "text": "", "images": images }),
    ) catch {
      _ => None
    }
    assert_true(start is None)
    assert_true(steer is None)
  }
  let missing : @protocol.StartPayload? = Some(
    @json.from_json({
      "task": "",
      "session": "session",
      "workspace": "/project",
    }),
  ) catch {
    _ => None
  }
  assert_true(missing is None)
  let input : @protocol.SteerPayload = {
    text: "",
    images: ["data:image/png;base64,iVBORw0KGgo="],
    run_id: Some("run"),
    submission_id: Some("submission"),
  }
  let decoded : @protocol.SteerPayload = @json.from_json(input.to_json())
  assert_eq(decoded, input)
}

///|
test "terminal.open carries an optional command and omits absent fields" {
  let plain : @protocol.TerminalOpenPayload = @json.from_json({
    "session": "session-1",
    "workspace": null,
    "cols": 80,
    "rows": 24,
  })
  @debug.assert_eq(plain.to_json(), {
    "session": "session-1",
    "cols": 80,
    "rows": 24,
  })
  let command : @protocol.TerminalOpenPayload = @json.from_json({
    "session": "session-1",
    "workspace": "/workspace",
    "cols": 80,
    "rows": 24,
    "command": "moon test",
  })
  assert_eq(command.command, Some("moon test"))
  let missing_rows : @protocol.TerminalOpenPayload? = Some(
    @json.from_json({ "session": "session-1", "cols": 80 }),
  ) catch {
    _ => None
  }
  assert_true(missing_rows is None)
}

///|
test "approval snapshots preserve accepted replies and reject malformed revisions" {
  let row : Json = {
    "id": "ap-1",
    "session": "s1",
    "run_id": "r1",
    "tool_name": "mbtx",
    "detail": "demo",
    "answered": true,
  }
  let snapshot : @protocol.ApprovalSnapshot = @json.from_json({
    "generation": 2,
    "approvals": [row],
  })
  assert_true(snapshot.approvals[0].answered)
  let roundtrip : @protocol.ApprovalSnapshot = @json.from_json(
    snapshot.to_json(),
  )
  assert_eq(snapshot, roundtrip)
  assert_true(
    @protocol.Notification::from_wire("agent.approvals", snapshot.to_json())
    is Some(AgentApprovals(_)),
  )
  for
    invalid in [
      ({ "approvals": [] } : Json),
      { "generation": -1, "approvals": [] },
      { "generation": null, "approvals": [] },
      { "generation": 0 },
      { "generation": 0, "approvals": null },
      {
        "generation": 1,
        "approvals": [
          {
            "id": "ap-1",
            "session": "s1",
            "tool_name": "mbtx",
            "detail": "demo",
          },
        ],
      },
    ] {
    let decoded : @protocol.ApprovalSnapshot? = Some(@json.from_json(invalid)) catch {
      _ => None
    }
    assert_true(decoded is None)
  }
}

///|
/// Approval is a closed choice like thinking: an unknown value fails the
/// request rather than quietly running the engine under a different policy.
test "agent payload codecs reject unsupported approval values" {
  let ask : @protocol.OpenSeekApproval = @json.from_json(Json("ask"))
  assert_eq(ask, ApprovalAsk)
  @debug.assert_eq(@protocol.ApprovalReview.to_json(), Json("review"))
  for value in [Json("never"), Json("Review"), Json(true)] {
    let start : @protocol.StartPayload? = Some(
      @json.from_json({
        "task": "inspect",
        "images": [],
        "session": "session-1",
        "workspace": "/project",
        "approval": value,
      }),
    ) catch {
      _ => None
    }
    assert_true(start is None)
  }
}
