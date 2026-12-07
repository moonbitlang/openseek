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
test "frame follow-ups decode the question and optional dialog title" {
  let decode = (text : String) => {
    ArtifactFrameMessage::decode(@js.Value::from_json_string(text))
  }
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"prompt\":\" Explain this result. \",\"title\":\"\"}",
    )
    is Some(
      ArtifactFollowup(token="t", prompt="Explain this result.", title=""),
    ),
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"prompt\":\"  \",\"title\":\"Explain\"}",
    )
    is None,
  )
  assert_true(
    decode(
      "{\"type\":\"openseek-artifact-followup\",\"version\":2,\"token\":\"t\",\"prompt\":\"Explain this result.\",\"title\":42}",
    )
    is None,
  )
}

///|
test "artifact_srcdoc keeps doctype first for standards mode" {
  let doc = artifact_srcdoc(
    "  <!DOCTYPE html>\n<html lang=\"zh-CN\"><body><p>Hi</p></body></html>",
    "tok",
    followup_enabled=false,
    theme="light",
    locale="zh-CN",
  )
  assert_true(doc.has_prefix("<!doctype html><meta "))
  assert_false(doc.contains("<!DOCTYPE html>"))
  assert_true(
    doc.contains("<html lang=\"zh-CN\"><body><p>Hi</p></body></html>"),
  )
  let fragment = artifact_srcdoc(
    "<div>Hello</div>",
    "tok",
    followup_enabled=false,
    theme="dark",
    locale="en",
    font_size=20,
  )
  assert_true(fragment.has_prefix("<!doctype html><meta "))
  assert_true(fragment.contains("const initialFontSize = 20;"))
  assert_true(fragment.contains("<div>Hello</div>"))
}
