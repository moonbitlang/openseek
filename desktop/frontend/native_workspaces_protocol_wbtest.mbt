///|
test "Workspaces encodes project identity, actions and nullable fields" {
  let unavailable : NativeWorkspacesSnapshot = Unavailable
  assert_eq(unavailable.encode(scope="scope-a"), Json::null())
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
          {
            session: "s1",
            title: "Notes",
            worktree: Some("wt-1"),
            current: true,
            can_open: true,
          },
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
        "actions": ["showMore"],
        "chats": [
          {
            "session": "s1",
            "title": "Notes",
            "worktree": "wt-1",
            "current": true,
            "actions": ["openConversation"],
          },
        ],
      },
    ],
    "loading": false,
    "scope": "scope-a",
    "actions": ["refreshDevices"],
    "error": Json::null(),
    "inWorkspace": true,
  }
  assert_eq(snapshot.encode(scope="scope-a"), expected)
}
