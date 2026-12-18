///|
async test "file share RPC checks account authority before capturing workspace files" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="seekmoon-file-share-auth-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let store = signed_in_store(root)
  let state = @api.ApiState(engine="unused", auth=store)
  for (local_share, user_id) in [(false, "123"), (true, "other-account")] {
    let payload : @protocol.FileSharePayload = {
      source: { root: None, path: "not-a-file", max_bytes: None, },
      idempotency_key: "a".repeat(64),
      authorization: LocalAccount(user_id~),
    }
    let reply : @protocol.SessionShareReply = @json.from_json(
      invoke_shared(state, "fs.share_file", payload.to_json(), local_share~),
    )
    assert_true(
      reply is Failed(message~) &&
      message.contains(
        if local_share {
          "Sign-in changed"
        } else {
          "upload grant"
        },
      ),
    )
    assert_true(store.signed_in())
  }
}
