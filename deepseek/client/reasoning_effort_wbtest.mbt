///|
fn test_model_info(supported : Array[String]) -> @openai_oauth.ModelInfo {
  {
    slug: "test-model",
    display_name: "Test Model",
    description: None,
    context_window: None,
    default_reasoning_level: None,
    supported_reasoning_levels: supported,
    supports_images: false,
  }
}

///|
test "resolve_responses_reasoning_effort keeps reasoning enabled for Low" {
  assert_eq(
    resolve_responses_reasoning_effort(
      Low,
      None,
      Some(test_model_info(["none", "medium", "high"])),
    ),
    Some("medium"),
  )
  assert_eq(
    resolve_responses_reasoning_effort(
      Low,
      None,
      Some(test_model_info(["none", "minimal", "high"])),
    ),
    Some("minimal"),
  )
  assert_eq(
    resolve_responses_reasoning_effort(
      Low,
      None,
      Some(test_model_info(["none", "high"])),
    ),
    Some("high"),
  )
  assert_eq(
    resolve_responses_reasoning_effort(
      Low,
      None,
      Some(test_model_info(["none", "xhigh"])),
    ),
    Some("xhigh"),
  )
  assert_eq(
    resolve_responses_reasoning_effort(
      Low,
      None,
      Some(test_model_info(["none"])),
    ),
    Some("none"),
  )
}
