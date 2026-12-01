///|
test "one account identifier across official chat and search requests" {
  for path in ["/chat/completions", "/v1/chat/completions"] {
    let body : Json = { "stream": true }
    attach_id("https://api.deepseek.com" + path, body, "account-a")
    assert_eq(body, { "stream": true, "user_id": "account-a" })
  }
  let search : Json = { "tools": [] }
  attach_id(
    "https://api.deepseek.com/anthropic/v1/messages", search, "account-a",
  )
  assert_eq(search, { "tools": [], "metadata": { "user_id": "account-a" } })
  let other : Json = { "stream": false }
  attach_id("https://provider.example/chat/completions", other, "account-a")
  assert_eq(other, { "stream": false })
}
