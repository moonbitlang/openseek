///|
test "openai oauth protocol payloads and notifications round-trip" {
  let status : @protocol.OpenAIOAuthStatusPayload = {
    signed_in: true,
    account_id: Some("acct-42"),
    email: Some("dev@example.com"),
    plan_type: Some("pro"),
    login_in_progress: false,
    authorize_url: None,
    loopback_listening: false,
    models: [
      {
        slug: "gpt-6.2-sol",
        display_name: "GPT-6.2-Sol",
        description: Some("Flagship coding model"),
        context_window: Some(500_000),
        default_reasoning_level: Some("high"),
        supported_reasoning_levels: ["low", "medium", "high", "xhigh"],
        supports_images: true,
      },
    ],
    models_loading: false,
    models_error: None,
    last_error: None,
  }
  let decoded : @protocol.OpenAIOAuthStatusPayload = @json.from_json(
    ToJson::to_json(status),
  )
  assert_eq(decoded, status)

  let submit : @protocol.OpenAIOAuthSubmitCallbackPayload = {
    input: "http://localhost:1455/auth/callback?code=abc&state=xyz",
  }
  let decoded_submit : @protocol.OpenAIOAuthSubmitCallbackPayload = @json.from_json(
    ToJson::to_json(submit),
  )
  assert_eq(decoded_submit, submit)

  let note = @protocol.Notification::OpenAIOAuthChanged(status)
  assert_eq(note.wire_name(), "openai_auth.changed")
  assert_eq(
    @protocol.Notification::from_wire(note.wire_name(), note.params()),
    Some(note),
  )

  // Unknown fields are ignored and null optional fields decode as None.
  let sparse_json : Json = {
    "signed_in": false,
    "account_id": null,
    "email": null,
    "plan_type": null,
    "login_in_progress": false,
    "authorize_url": null,
    "loopback_listening": false,
    "models": [],
    "models_error": null,
    "last_error": null,
    "future_field": 123,
  }
  let sparse : @protocol.OpenAIOAuthStatusPayload = @json.from_json(sparse_json)
  assert_false(sparse.signed_in)
  assert_eq(sparse.account_id, None)
  assert_true(sparse.models.is_empty())

  // Missing required fields or wrong types fail cleanly.
  let bad_status : Result[@protocol.OpenAIOAuthStatusPayload, Error] = Ok(
    @json.from_json({}),
  ) catch {
    err => Err(err)
  }
  assert_true(bad_status is Err(_))

  let bad_type_status : Result[@protocol.OpenAIOAuthStatusPayload, Error] = Ok(
    @json.from_json({ "signed_in": "yes" }),
  ) catch {
    err => Err(err)
  }
  assert_true(bad_type_status is Err(_))

  let bad_submit : Result[@protocol.OpenAIOAuthSubmitCallbackPayload, Error] = Ok(
    @json.from_json({}),
  ) catch {
    err => Err(err)
  }
  assert_true(bad_submit is Err(_))
}
