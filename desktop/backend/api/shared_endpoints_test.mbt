///|
async fn signed_in_store(dir : @pathx.Path) -> @auth.AuthStore {
  let account : @protocol.AccountSession = {
    token: "ts_current",
    user: { user_id: "123", login: "test", avatar_url: "", },
  }
  let fixture : Json = {
    "version": 2,
    "server_url": @auth.AccountOrigin,
    "account": account.to_json(),
  }
  @fs.write_text(dir.join("auth.json").to_string(), fixture.stringify())
  let store = @auth.AuthStore::load(runtime_dir=dir)
  assert_true(store.account() == Some(account))
  store
}

///|
async fn invoke_shared(
  state : @api.ApiState,
  name : String,
  params : Json,
  local_share~ : Bool = false,
) -> Json {
  let endpoints = @api.endpoints(state, HostConnection(), local_share~)
  let matching = endpoints.filter(endpoint => endpoint.name() == name)
  assert_eq(matching.length(), 1)
  matching[0].invoke(params)
}

///|
async test "shared endpoints persist preferences and drafts without a window" {
  let dir = @fs.tmpdir(prefix="seekmoon-shared-endpoints-")
  defer @fs.remove(dir, recursive=true)
  let state = @api.ApiState(engine="unused-test-engine", runtime_dir=Path(dir))
  let language : @protocol.UiLanguagePreference = @json.from_json(
    invoke_shared(state, "app.language_get", {}),
  )
  assert_true(language.language is None)
  ignore(invoke_shared(state, "app.language_set", { "language": "zh-Hans" }))
  let url = "https://github.example/owner/repo/pull/42"
  let draft : @protocol.GithubDraft = {
    target: Line(path="src/main.mbt", side="RIGHT", line=8, head="revision"),
    body: "Keep the shared host draft.",
  }
  let drafts : @protocol.GithubDrafts = { url, drafts: [draft], }
  ignore(invoke_shared(state, "github.drafts_set", drafts.to_json()))
  let reopened = @api.ApiState(
    engine="unused-test-engine",
    runtime_dir=Path(dir),
  )
  let saved_language : @protocol.UiLanguagePreference = @json.from_json(
    invoke_shared(reopened, "app.language_get", {}),
  )
  assert_eq(saved_language.language, Some("zh-Hans"))
  let saved_drafts : @protocol.GithubDrafts = @json.from_json(
    invoke_shared(reopened, "github.drafts_get", { "url": url }),
  )
  assert_eq(saved_drafts.url, url)
  assert_true(saved_drafts.drafts == [draft])
  ignore(
    invoke_shared(reopened, "github.drafts_set", { "url": url, "drafts": [] }),
  )
  let cleared : @protocol.GithubDrafts = @json.from_json(
    invoke_shared(state, "github.drafts_get", { "url": url }),
  )
  assert_true(cleared.drafts.is_empty())
}

///|
async test "shared endpoints report signed-out sharing" {
  let dir = @fs.tmpdir(prefix="seekmoon-shared-share-")
  defer @fs.remove(dir, recursive=true)
  let state = @api.ApiState(engine="unused-test-engine")
  let share : @protocol.SessionShareReply = @json.from_json(
    invoke_shared(
      state,
      "session.share",
      {
        "source": {
          "session": "share-test",
          "workspace": dir,
          "title": "Shared session",
          "archived": false,
        },
        "generation": 1,
        "idempotency_key": "a".repeat(64),
        "authorization": { "kind": "local_account", "user_id": "123" },
      },
      local_share=true,
    ),
  )
  assert_true(share is SignInRequired)
}

///|
test "window-local path previews are absent from the shared catalog" {
  let state = @api.ApiState(engine="unused-test-engine")
  let endpoints = @api.endpoints(state, HostConnection())
  assert_true(
    !endpoints.any(endpoint => endpoint.name() == "host.open_path_preview"),
  )
  assert_true(
    !endpoints.any(endpoint => endpoint.name() == "host.reveal_resource"),
  )
  assert_true(
    !endpoints.any(endpoint => endpoint.name() == "auth.delete_account"),
  )
}

///|
async test "local account deletion endpoint rejects signed-out callers" {
  let state = @api.ApiState(engine="unused-test-engine")
  let reply : @protocol.AccountDeleteReply = @json.from_json(
    invoke_shared(
      state,
      "auth.delete_account",
      { "expected_user_id": "123" },
      local_share=true,
    ),
  )
  assert_true(reply is Unauthorized(cleanup_error=None))
}
