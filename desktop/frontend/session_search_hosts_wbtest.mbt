///|
test "HostSessionSearchState fences generations, discards stale replies, and resets on mode switch" {
  let local_dev = Device::active({
    ..empty_device_state(@interop.ChannelId::Local),
    bridge: BridgeState::Connected,
  })
  let state = HostSessionSearchState::empty().reconcile(
    WorkMode,
    "ceramic gasket",
    [local_dev],
  )
  assert_eq(state.generation, 1)
  assert_eq(state.query, "ceramic gasket")
  assert_true(state.hosts.get(Local) is Some(Pending))
  // Narrowing query increments generation and resets host to Pending.
  let next = state.reconcile(WorkMode, "ceramic gasket v2", [local_dev])
  assert_eq(next.generation, 2)
  assert_true(next.hosts.get(Local) is Some(Pending))
  // A stale reply for generation 1 is discarded.
  let after_stale = next.apply_reply(
    Local,
    1,
    Ok({
      hits: [
        {
          session: "stale",
          workspace: "/workspace",
          title: "Release notes",
          archived: false,
          updated_at_ms: Some(1.0),
          title_matched: false,
          excerpt: Some({
            text: "Use the ceramic gasket.",
            role: Assistant,
            match_start: 8,
            match_end: 22,
          }),
        },
      ],
      errors: [],
      has_more: false,
      generation: 1,
      cancelled: false,
      body_error: None,
    }),
  )
  assert_true(after_stale.hosts.get(Local) is Some(Pending))
  // A matching generation 2 reply is accepted.
  let after_fresh = after_stale.apply_reply(
    Local,
    2,
    Ok({
      hits: [],
      errors: [],
      has_more: true,
      generation: 2,
      cancelled: false,
      body_error: Some({
        code: "rg_unavailable",
        message: "cli/rg unavailable",
      }),
    }),
  )
  assert_true(
    after_fresh.hosts.get(Local)
    is Some(
      Ready(has_more=true, body_error=Some({ code: "rg_unavailable", .. }), ..),
    ),
  )
  // Switching to ChatMode clears host search state and bumps generation.
  let cleared = after_fresh.reconcile(ChatMode, "ceramic gasket v2", [local_dev])
  assert_eq(cleared.generation, 3)
  assert_eq(cleared.query, "")
  assert_true(cleared.hosts.is_empty())
}

///|
test "sidebar body search deduplicates title+body hits, keeps live-only scope, and preserves keyboard order" {
  let dispatch : @cmd.Emit[Msg] = @cmd.Emit(_ => @cmd.none)
  let workspace = @interop.ChannelId::Local.test_resource("/workspace")
  let dev = {
    ..empty_device_state(@interop.ChannelId::Local),
    bridge: BridgeState::Connected,
    workspaces: [
      Workspace(workspace, sessions=[
        @transcript.SessionListItem::{
          id: "release",
          title: Some("Release notes"),
          workspace,
          workspace_name: "/workspace",
          updated_at_ms: Some(2.0),
          model_settings: None,
          pull_requests: [],
        },
        @transcript.SessionListItem::{
          id: "both",
          title: Some("Ceramic gasket checklist"),
          workspace,
          workspace_name: "/workspace",
          updated_at_ms: Some(3.0),
          model_settings: None,
          pull_requests: [],
        },
      ]),
    ],
    archived: [
      @transcript.SessionListItem::{
        id: "archived-hit",
        title: Some("Old notes"),
        workspace,
        workspace_name: "/workspace",
        updated_at_ms: Some(1.0),
        model_settings: None,
        pull_requests: [],
      },
    ],
  }
  let model = {
    ..initial_model(desktop=true),
    sidebar_mode: WorkMode,
    devices: [Device::active(dev)],
  }
  let (_, model) = update(
    dispatch,
    SessionSearch(Changed("ceramic gasket")),
    model,
  )
  let gen = model.session_search_hosts.generation
  // While body search is Pending, title hit is already visible and searching_bodies is true.
  let pending_input = model.sidebar_component_input()
  assert_true(pending_input.search_state.searching_bodies)
  assert_eq(pending_input.search_results().length(), 1)
  assert_eq(pending_input.search_results()[0].conversation(), "both")
  // Host replies with body hit for "release", deduplicated hit for "both", and an archived hit (ignored).
  let (_, model) = update(
    dispatch,
    SessionSearchBodyLoaded(
      channel=Local,
      generation=gen,
      result=Ok({
        hits: [
          {
            session: "release",
            workspace: "/workspace",
            title: "Release notes",
            archived: false,
            updated_at_ms: Some(2.0),
            title_matched: false,
            excerpt: Some({
              text: "Use the ceramic gasket.",
              role: Assistant,
              match_start: 8,
              match_end: 22,
            }),
          },
          {
            session: "both",
            workspace: "/workspace",
            title: "Ceramic gasket checklist",
            archived: false,
            updated_at_ms: Some(3.0),
            title_matched: true,
            excerpt: Some({
              text: "Bring a spare ceramic gasket.",
              role: User,
              match_start: 14,
              match_end: 28,
            }),
          },
          {
            session: "archived-hit",
            workspace: "/workspace",
            title: "Old notes",
            archived: true,
            updated_at_ms: Some(1.0),
            title_matched: false,
            excerpt: Some({
              text: "Archived ceramic gasket",
              role: Assistant,
              match_start: 9,
              match_end: 23,
            }),
          },
        ],
        errors: [],
        has_more: false,
        generation: gen,
        cancelled: false,
        body_error: None,
      }),
    ),
    model,
  )
  let settled = model.sidebar_component_input()
  assert_false(settled.search_state.searching_bodies)
  let ids = settled.search_results()
  assert_eq(ids.length(), 2)
  assert_eq(ids[0].conversation(), "both")
  assert_eq(ids[1].conversation(), "release")
  assert_true(settled.search_state.excerpts.get(ids[0]) is Some(_))
  assert_eq(
    settled.search_state.excerpts.get(ids[1]).map(e => e.text),
    Some("Use the ceramic gasket."),
  )
}
