///|
test "Workspaces V1 encodes project identity, actions and nullable fields" {
  let unavailable : NativeWorkspacesSnapshot = Unavailable
  assert_eq(unavailable.encode(V1), Json::null())
  let snapshot : NativeWorkspacesSnapshot = Catalog(
    account="123",
    devices=[
      {
        id: "remote.mac",
        name: "Mac",
        hostname: Some("lab.local"),
        online: true,
        project_notice: Some(Failed("Cannot read projects")),
      },
      {
        id: "remote.pc",
        name: "PC",
        hostname: None,
        online: false,
        project_notice: None,
      },
    ],
    projects=[
      {
        id: { account: "123", channel: "remote.mac", root: "/lab", },
        title: "Lab",
        current: true,
        can_create: false,
        has_more: true,
        chats: [
          { session: "s1", title: "Notes", current: true, can_open: true, },
        ],
      },
    ],
    loading=false,
    can_refresh=true,
    error=None,
    in_workspace=true,
  )
  let expected : Json = {
    "account": "123",
    "devices": [
      {
        "id": "remote.mac",
        "name": "Mac",
        "hostname": "lab.local",
        "online": true,
        "projectNotice": { "kind": "failed", "text": "Cannot read projects" },
      },
      {
        "id": "remote.pc",
        "name": "PC",
        "hostname": Json::null(),
        "online": false,
        "projectNotice": Json::null(),
      },
    ],
    "projects": [
      {
        "id": { "account": "123", "channel": "remote.mac", "root": "/lab" },
        "title": "Lab",
        "current": true,
        "canCreate": false,
        "hasMore": true,
        "chats": [
          {
            "session": "s1",
            "title": "Notes",
            "current": true,
            "canOpen": true,
          },
        ],
      },
    ],
    "loading": false,
    "canRefresh": true,
    "error": Json::null(),
    "inWorkspace": true,
  }
  assert_eq(snapshot.encode(V1), expected)
  assert_true(
    snapshot.encode(V2(scope="scope-a"))
    is {
      "scope": String("scope-a"),
      "actions": [String("refreshDevices")],
      "projects": [
        {
          "actions": [String("showMore")],
          "chats": [{ "actions": [String("openConversation")], .. }],
          ..
        },
      ],
      ..
    },
  )
}
