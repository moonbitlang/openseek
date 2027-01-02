///|
async test "a session an external agent owns is refused natively" {
  let root = @fs.tmpdir(prefix="openseek-agent-")
  defer @fs.remove(root, recursive=true)
  let store = @store.SessionStore(root)
  let id = @agent_session.SessionId("s1")
  store.require_native(id)
  assert_eq(store.agent(id), None)
  store.save_agent(id, { agent: "agy", agent_session: "abc", })
  let session = @agent_session.Session(id, system_prompt="")
  let session = store.append(session, User(UserMessage(Content([Text("hi")]))))
  assert_true(refused(() => store.require_native(id)))
  assert_true(
    refused(() => {
      ignore(
        store.compact(session, content="x", from_sequence=1, to_sequence=1),
      )
    }),
  )
  assert_true(
    refused(() => ignore(store.fork(id, SessionId("s2"), system_prompt=""))),
  )
}

///|
async test "a session is bound to an agent once, before it has a transcript" {
  let root = @fs.tmpdir(prefix="openseek-agent-")
  defer @fs.remove(root, recursive=true)
  let store = @store.SessionStore(root)
  let first = @agent_session.SessionId("s1")
  let owner : @store.SessionAgent = { agent: "agy", agent_session: "abc", }
  store.save_agent(first, owner)
  assert_true(
    refused(() => store.save_agent(first, { ..owner, agent_session: "xyz", })),
  )
  assert_eq(store.agent(first), Some(owner))
  let native = @agent_session.SessionId("s2")
  ignore(
    store.append(
      Session(native, system_prompt=""),
      User(UserMessage(Content([Text("hi")]))),
    ),
  )
  assert_true(refused(() => store.save_agent(native, owner)))
  store.require_native(native)
}

///|
async fn refused(action : async () -> Unit) -> Bool {
  try action() catch {
    _ => true
  } noraise {
    _ => false
  }
}
