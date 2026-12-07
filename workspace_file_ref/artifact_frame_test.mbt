///|
test "artifact_srcdoc preserves standards mode, CSP, host tokens, and resize script" {
  let doc = @workspace_file_ref.artifact_srcdoc(
    "  <!DOCTYPE html>\n<html lang=\"zh-CN\"><body><p>Hi</p></body></html>",
    bridge_script="window.openseekArtifact = {};",
  )
  assert_true(doc.has_prefix("<!doctype html><meta "))
  assert_false(doc.contains("<!DOCTYPE html>"))
  assert_true(doc.contains("Content-Security-Policy"))
  assert_true(doc.contains("--host-surface:"))
  assert_true(doc.contains("--host-accent:"))
  assert_true(doc.contains("window.openseekArtifact = {};"))
  assert_true(doc.contains("openseek-artifact-height"))
  assert_true(doc.contains("__openseek_artifact_error"))
  assert_true(
    doc.contains("<html lang=\"zh-CN\"><body><p>Hi</p></body></html>"),
  )
  let fragment = @workspace_file_ref.artifact_srcdoc(
    "\u{FEFF}<div>Hello</div>",
    bridge_script="",
  )
  assert_true(fragment.has_prefix("<!doctype html><meta "))
  assert_false(fragment.contains("\u{FEFF}"))
  assert_true(fragment.contains("<div>Hello</div>"))
}
