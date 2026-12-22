///|
test "artifact_srcdoc preserves standards mode, CSP, host tokens, and leading resize/error script" {
  let doc = @workspace_file_ref.artifact_srcdoc(
    "  <!DOCTYPE html>\n<html lang=\"zh-CN\"><body><p>Hi</p></body></html>",
    bridge_script="window.openseekArtifact = {};",
  )
  assert_true(doc.has_prefix("<!doctype html><meta "))
  assert_false(doc.contains("<!DOCTYPE html>"))
  assert_true(doc.contains("Content-Security-Policy"))
  assert_true(doc.contains("--host-surface:"))
  assert_true(doc.contains("--host-accent:"))
  assert_true(doc.contains("const parent = window.parent;"))
  assert_true(doc.contains("window.openseekArtifact = {};"))
  assert_true(doc.contains("openseek-artifact-height"))
  assert_true(doc.contains("currentCSSZoom"))
  assert_true(doc.contains("__openseek_artifact_error"))
  let content_pos = doc
    .find("<html lang=\"zh-CN\"><body><p>Hi</p></body></html>")
    .unwrap()
  assert_true(doc.find("openseek-artifact-height").unwrap() < content_pos)
  assert_true(doc.find("__openseek_artifact_error").unwrap() < content_pos)
  assert_true(doc.find("window.openseekArtifact = {};").unwrap() < content_pos)
  let fragment = @workspace_file_ref.artifact_srcdoc(
    "\u{FEFF}<div>Hello</div>",
    bridge_script="",
  )
  assert_true(fragment.has_prefix("<!doctype html><meta "))
  assert_false(fragment.contains("\u{FEFF}"))
  assert_true(fragment.contains("<div>Hello</div>"))
}

///|
test "artifact_srcdoc strips SVG XML prolog and doctype internal DTD subset cleanly" {
  let svg =
    #|<?xml version="1.0" encoding="UTF-8"?>
    #|<!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd" [
    #|  <!ENTITY accent "#315fe5">
    #|]>
    #|<svg viewBox="0 0 100 100"><rect width="100" height="100"/></svg>
  let doc = @workspace_file_ref.artifact_srcdoc(svg, bridge_script="")
  assert_true(doc.has_prefix("<!doctype html><meta "))
  assert_false(doc.contains("<?xml"))
  assert_false(doc.contains("<!DOCTYPE svg"))
  assert_false(doc.contains("<!ENTITY"))
  assert_false(doc.contains("]>"))
  assert_true(
    doc.has_suffix(
      "\n<svg viewBox=\"0 0 100 100\"><rect width=\"100\" height=\"100\"/></svg>",
    ),
  )
}

///|
test "artifact_srcdoc binds height_token when provided and omits it by default" {
  let untokenized = @workspace_file_ref.artifact_srcdoc(
    "<div>Plain</div>",
    bridge_script="",
  )
  assert_true(untokenized.contains("const heightToken = null;"))
  assert_true(
    untokenized.contains("const postHeight = parent.postMessage.bind(parent);"),
  )
  assert_true(
    untokenized.contains(
      "{ type: \"openseek-artifact-height\", height, token: heightToken }",
    ),
  )
  let tokenized = @workspace_file_ref.artifact_srcdoc(
    "<div>Tokenized</div>",
    bridge_script="",
    height_token="frame-height-token",
  )
  assert_true(tokenized.contains("const heightToken = \"frame-height-token\";"))
  assert_false(tokenized.contains("const heightToken = null;"))
}
