///|
test "conversation workspace payload defaults recreate and rejects malformed inputs" {
  let defaulted : @protocol.ConversationWorkspacePayload = @json.from_json({
    "session": "independent",
  })
  @debug.assert_eq(defaulted, { session: "independent", recreate: false, })
  @debug.assert_eq(defaulted.to_json(), {
    "session": "independent",
    "recreate": false,
  })
  let recreate : @protocol.ConversationWorkspacePayload = {
    session: "independent",
    recreate: true,
  }
  let encoded = recreate.to_json()
  @debug.assert_eq(encoded, { "session": "independent", "recreate": true })
  let decoded : @protocol.ConversationWorkspacePayload = @json.from_json(
    encoded,
  )
  @debug.assert_eq(decoded, recreate)
  let invalid : Array[Json] = [
    {},
    { "session": null },
    { "session": 1 },
    { "session": "independent", "recreate": "true" },
  ]
  for raw in invalid {
    let refused = try {
      let _ : @protocol.ConversationWorkspacePayload = @json.from_json(raw)
      false
    } catch {
      _ => true
    }
    assert_true(refused)
  }
}

///|
test "conversation workspace reply encodes optional directory as string or null" {
  let workspace = "/home/user/.openseek/conversation/workspaces"
  let directory = "/home/user/.openseek/conversation/workspaces/independent"
  let draft : @protocol.ConversationWorkspaceReply = {
    workspace,
    directory: None,
    missing: false,
    shared: false,
  }
  let draft_json = draft.to_json()
  @debug.assert_eq(draft_json, {
    "workspace": workspace,
    "directory": null,
    "missing": false,
    "shared": false,
  })
  let decoded_draft : @protocol.ConversationWorkspaceReply = @json.from_json(
    draft_json,
  )
  @debug.assert_eq(decoded_draft, draft)
  let omitted_directory : @protocol.ConversationWorkspaceReply = @json.from_json({
      "workspace": workspace,
      "missing": true,
      "shared": false,
    },
  )
  @debug.assert_eq(omitted_directory, {
    workspace,
    directory: None,
    missing: true,
    shared: false,
  })
  let allocated : @protocol.ConversationWorkspaceReply = {
    workspace,
    directory: Some(directory),
    missing: false,
    shared: true,
  }
  let allocated_json = allocated.to_json()
  @debug.assert_eq(allocated_json, {
    "workspace": workspace,
    "directory": directory,
    "missing": false,
    "shared": true,
  })
  let decoded_allocated : @protocol.ConversationWorkspaceReply = @json.from_json(
    allocated_json,
  )
  @debug.assert_eq(decoded_allocated, allocated)
  let invalid : Array[Json] = [
    { "directory": null, "missing": false, "shared": false },
    {
      "workspace": workspace,
      "directory": [directory],
      "missing": false,
      "shared": false,
    },
    {
      "workspace": workspace,
      "directory": 42,
      "missing": false,
      "shared": false,
    },
    { "workspace": workspace, "directory": null, "shared": false },
    { "workspace": workspace, "directory": null, "missing": false },
  ]
  for raw in invalid {
    let refused = try {
      let _ : @protocol.ConversationWorkspaceReply = @json.from_json(raw)
      false
    } catch {
      _ => true
    }
    assert_true(refused)
  }
}
