///|
test "frame messages decode heights with required token and only current-version state" {
  let decode = (text : String) => {
    ArtifactFrameMessage::decode(@js.Value::from_json_string(text))
  }
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-height\",\"token\":\"t\",\"height\":120.2}",
    )
    is Some(ArtifactHeight(token="t", height=121)),
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-height\",\"token\":\"t\",\"height\":9000}",
    )
    is Some(ArtifactHeight(token="t", height=9000)),
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-height\",\"token\":\"t\",\"height\":25000}",
    )
    is Some(ArtifactHeight(token="t", height=16000)),
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-height\",\"token\":\"t\",\"height\":1}",
    )
    is Some(ArtifactHeight(token="t", height=64)),
  )
  // Height messages without a non-empty frame token are rejected.
  assert_true(
    decode("{\"type\":\"openseek-artifact-height\",\"height\":120}") is None,
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-height\",\"token\":\"\",\"height\":120}",
    )
    is None,
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-state\",\"version\":2,\"token\":\"t\",\"payload\":\"{}\"}",
    )
    is Some(ArtifactState(token="t", payload=Some("{}"))),
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-state\",\"version\":2,\"token\":\"t\",\"payload\":null}",
    )
    is Some(ArtifactState(token="t", payload=None)),
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-state\",\"version\":1,\"token\":\"t\",\"title\":\"x\",\"state\":{}}",
    )
    is None,
  )
  assert_true(decode("null") is None)
  assert_true(decode("\"openseek-artifact-state\"") is None)
}

///|
test "frame follow-ups decode bounded prompts/titles and validate tokens" {
  let decode = (text : String) => {
    ArtifactFrameMessage::decode(@js.Value::from_json_string(text))
  }
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"followupToken\":\"ft\",\"prompt\":\" Explain this result. \",\"title\":\"\"}",
    )
    is Some(
      ArtifactFollowup(
        token="t",
        followup_token="ft",
        prompt="Explain this result.",
        title="",
      ),
    ),
  )
  // Missing, empty, or non-string closure-private follow-up tokens are rejected.
  for
    bad in [
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"prompt\":\"Explain this result.\",\"title\":\"\"}",
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"followupToken\":\"\",\"prompt\":\"Explain this result.\",\"title\":\"\"}",
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"followupToken\":123,\"prompt\":\"Explain this result.\",\"title\":\"\"}",
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"followupToken\":\"ft\",\"prompt\":\"  \",\"title\":\"Explain\"}",
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"followupToken\":\"ft\",\"prompt\":\"Explain this result.\",\"title\":42}",
    ] {
    assert_true(decode(bad) is None)
  }
  // Oversized prompt (>16 KiB) and oversized title (>160 chars) are rejected.
  let exact_title = "a".repeat(ARTIFACT_FOLLOWUP_MAX_TITLE_CHARS)
  let long_title = "a".repeat(ARTIFACT_FOLLOWUP_MAX_TITLE_CHARS + 1)
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"followupToken\":\"ft\",\"prompt\":\"ok\",\"title\":\"\{exact_title}\"}",
    )
    is Some(ArtifactFollowup(..)),
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"followupToken\":\"ft\",\"prompt\":\"ok\",\"title\":\"\{long_title}\"}",
    )
    is None,
  )
  let exact_prompt = "x".repeat(ARTIFACT_FOLLOWUP_MAX_PROMPT_BYTES)
  let long_prompt = "x".repeat(ARTIFACT_FOLLOWUP_MAX_PROMPT_BYTES + 1)
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"followupToken\":\"ft\",\"prompt\":\"\{exact_prompt}\",\"title\":\"\"}",
    )
    is Some(ArtifactFollowup(..)),
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"followupToken\":\"ft\",\"prompt\":\"\{long_prompt}\",\"title\":\"\"}",
    )
    is None,
  )
}

///|
test "artifact_srcdoc decouples inbound/outbound tokens and hardens followup gate" {
  let doc = artifact_srcdoc(
    "  <!DOCTYPE html>\n<html lang=\"zh-CN\"><body><p>Hi</p></body></html>",
    "inbound-tok",
    context_token="outbound-ctx-tok",
    followup_token=None,
    theme="light",
    locale="zh-CN",
  )
  assert_true(doc.has_prefix("<!doctype html><meta "))
  assert_false(doc.contains("<!DOCTYPE html>"))
  assert_false(doc.contains("sendFollowUpMessage"))
  assert_false(doc.contains("followupToken"))
  assert_true(doc.contains("const heightToken = \"inbound-tok\";"))
  assert_true(doc.contains("const token = \"inbound-tok\";"))
  assert_true(doc.contains("const contextToken = \"outbound-ctx-tok\";"))
  assert_true(doc.contains("data.token !== contextToken"))
  assert_true(doc.contains("document.currentScript?.remove();"))
  assert_true(
    doc.contains("<html lang=\"zh-CN\"><body><p>Hi</p></body></html>"),
  )
  let interactive = artifact_srcdoc(
    "<div>Hello</div>",
    "inbound-tok",
    context_token="outbound-ctx-tok",
    followup_token=Some("ftok-123"),
    theme="dark",
    locale="en",
    font_size=20,
  )
  assert_true(interactive.has_prefix("<!doctype html><meta "))
  assert_true(interactive.contains("const initialFontSize = 20;"))
  assert_true(interactive.contains("const followupToken = \"ftok-123\";"))
  assert_true(interactive.contains("sendFollowUpMessage"))
  assert_true(interactive.contains("isActiveGetter.bind(userActivation)"))
  assert_false(interactive.contains("\"touchend\""))
  assert_true(interactive.contains("<div>Hello</div>"))
}

///|
test "is_frame_above_viewport identifies only laid-out frames above the transcript top edge" {
  // Strictly above viewport top (100px) and exact +1.0 threshold: compensate scrollTop.
  assert_true(is_frame_above_viewport(-20.0, 600.0, 100.0, 100.0))
  assert_true(is_frame_above_viewport(50.0, 600.0, 1.0, 100.0))
  assert_true(is_frame_above_viewport(101.0, 600.0, 1.0, 100.0))
  assert_true(is_frame_above_viewport(50.0, 0.0, 10.0, 100.0))
  // Straddling or inside viewport: leave scrollTop untouched.
  assert_false(is_frame_above_viewport(101.1, 600.0, 1.0, 100.0))
  assert_false(is_frame_above_viewport(120.0, 600.0, 40.0, 100.0))
  assert_false(is_frame_above_viewport(400.0, 600.0, 200.0, 100.0))
  // Zero-sized / unlaid-out frame: never falsely anchored.
  assert_false(is_frame_above_viewport(0.0, 0.0, 0.0, 100.0))
}
