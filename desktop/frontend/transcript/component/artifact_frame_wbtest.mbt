///|
test "frame messages decode heights within bounds and only current-version state" {
  let decode = (text : String) => {
    ArtifactFrameMessage::decode(@js.Value::from_json_string(text))
  }
  assert_true(
    decode("{\"type\":\"openseek-artifact-height\",\"height\":120.2}")
    is Some(ArtifactHeight(121)),
  )
  assert_true(
    decode("{\"type\":\"openseek-artifact-height\",\"height\":9000}")
    is Some(ArtifactHeight(9000)),
  )
  assert_true(
    decode("{\"type\":\"openseek-artifact-height\",\"height\":25000}")
    is Some(ArtifactHeight(16000)),
  )
  assert_true(
    decode("{\"type\":\"openseek-artifact-height\",\"height\":1}")
    is Some(ArtifactHeight(64)),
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
test "frame follow-ups decode the question, followup token, and optional dialog title" {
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
  // Missing or empty closure-private follow-up tokens are rejected.
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"prompt\":\"Explain this result.\",\"title\":\"\"}",
    )
    is None,
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"followupToken\":\"\",\"prompt\":\"Explain this result.\",\"title\":\"\"}",
    )
    is None,
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"followupToken\":\"ft\",\"prompt\":\"  \",\"title\":\"Explain\"}",
    )
    is None,
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"followupToken\":\"ft\",\"prompt\":\"Explain this result.\",\"title\":42}",
    )
    is None,
  )
}

///|
test "artifact_srcdoc keeps doctype first and gates sendFollowUpMessage on followup_token" {
  let doc = artifact_srcdoc(
    "  <!DOCTYPE html>\n<html lang=\"zh-CN\"><body><p>Hi</p></body></html>",
    "tok",
    followup_token=None,
    theme="light",
    locale="zh-CN",
  )
  assert_true(doc.has_prefix("<!doctype html><meta "))
  assert_false(doc.contains("<!DOCTYPE html>"))
  assert_false(doc.contains("sendFollowUpMessage"))
  assert_false(doc.contains("followupToken"))
  assert_true(doc.contains("document.currentScript?.remove();"))
  assert_true(
    doc.contains("<html lang=\"zh-CN\"><body><p>Hi</p></body></html>"),
  )
  let interactive = artifact_srcdoc(
    "<div>Hello</div>",
    "tok",
    followup_token=Some("ftok-123"),
    theme="dark",
    locale="en",
    font_size=20,
  )
  assert_true(interactive.has_prefix("<!doctype html><meta "))
  assert_true(interactive.contains("const initialFontSize = 20;"))
  assert_true(interactive.contains("const followupToken = \"ftok-123\";"))
  assert_true(interactive.contains("sendFollowUpMessage"))
  assert_true(interactive.contains("<div>Hello</div>"))
}

///|
test "is_frame_above_viewport identifies only laid-out frames above the transcript top edge" {
  // Strictly above viewport top (100px): compensate scrollTop.
  assert_true(is_frame_above_viewport(50.0, 600.0, 1.0, 100.0))
  assert_true(is_frame_above_viewport(100.5, 600.0, 1.0, 100.0))
  // Straddling or inside viewport: leave scrollTop untouched.
  assert_false(is_frame_above_viewport(120.0, 600.0, 40.0, 100.0))
  assert_false(is_frame_above_viewport(400.0, 600.0, 200.0, 100.0))
  // Zero-sized / unlaid-out frame: never falsely anchored.
  assert_false(is_frame_above_viewport(0.0, 0.0, 0.0, 100.0))
}
