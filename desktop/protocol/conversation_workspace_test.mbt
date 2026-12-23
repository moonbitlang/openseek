///|
test "conversation workspace payload and reply round-trip allocated and empty directories" {
  let default_query : @protocol.ConversationWorkspacePayload = @json.from_json({
    "session": "desktop-1",
  })
  @debug.assert_eq(default_query, { session: "desktop-1", recreate: false, })
  @debug.assert_eq(default_query.to_json(), {
    "session": "desktop-1",
    "recreate": false,
  })
  let recreate_query : @protocol.ConversationWorkspacePayload = {
    session: "desktop-1",
    recreate: true,
  }
  @debug.assert_eq(@json.from_json(recreate_query.to_json()), recreate_query)

  let draft : @protocol.ConversationWorkspaceReply = {
    workspace: "/host/conversation/workspaces",
    directory: None,
    missing: false,
    shared: false,
  }
  @debug.assert_eq(draft.to_json(), {
    "workspace": "/host/conversation/workspaces",
    "directory": null,
    "missing": false,
    "shared": false,
  })
  @debug.assert_eq(@json.from_json(draft.to_json()), draft)
  let omitted_directory : @protocol.ConversationWorkspaceReply = @json.from_json({
      "workspace": "/host/conversation/workspaces",
      "missing": false,
      "shared": false,
    },
  )
  @debug.assert_eq(omitted_directory, draft)

  let allocated : @protocol.ConversationWorkspaceReply = {
    workspace: "/host/conversation/workspaces",
    directory: Some("/host/conversation/workspaces/desktop-1"),
    missing: false,
    shared: true,
  }
  @debug.assert_eq(allocated.to_json(), {
    "workspace": "/host/conversation/workspaces",
    "directory": "/host/conversation/workspaces/desktop-1",
    "missing": false,
    "shared": true,
  })
  @debug.assert_eq(@json.from_json(allocated.to_json()), allocated)

  for
    raw in (
      [
        {
          "workspace": "/host/conversation/workspaces",
          "directory": ["/host/conversation/workspaces/desktop-1"],
          "missing": false,
          "shared": false,
        },
        {
          "workspace": "/host/conversation/workspaces",
          "directory": 3,
          "missing": false,
          "shared": false,
        },
        { "directory": null, "missing": false, "shared": false },
      ] : Array[Json]) {
    let decoded : @protocol.ConversationWorkspaceReply? = Some(
      @json.from_json(raw),
    ) catch {
      _ => None
    }
    assert_true(decoded is None)
  }
}
