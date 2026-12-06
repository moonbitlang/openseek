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
}
