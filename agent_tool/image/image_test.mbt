///|
async test "image retains bytes independently of the source and detects extension-less formats" {
  let root = @fs.tmpdir(prefix="openseek-image-")
  defer @fs.remove(root, recursive=true)
  let bytes = @fs.read_binary("deepseek/client/testdata/two-colors.png")
  @fs.write_binary("\{root}/picture", bytes)
  let tools = @agent_tool.Tools([@image.definition(workspace_root=root)])
  tools.set_image_input_supported(true)
  let action = @agent_tool.execute_tool_call(
    @agent_tool.AgentToolCall::from_arguments("image", { "path": "picture" }),
    tools,
  )
  guard action is Respond(output) else { fail("expected image response") }
  assert_false(output.is_error, msg=output.content)
  @fs.remove("\{root}/picture")
  assert_true(
    output.images is [saved] && saved == @protocol.Image::from_bytes(bytes),
  )
  assert_true(output.data is Some({ "media_type": "image/png", .. }))
  assert_false(output.content.contains("base64"))
  tools.set_image_input_supported(false)
  let blocked = @agent_tool.execute_tool_call(
    @agent_tool.AgentToolCall::from_arguments("image", { "path": "picture" }),
    tools,
  )
  guard blocked is Respond(output) else { fail("expected refusal") }
  assert_true(output.is_error)
  assert_true(output.content.contains("model route"))
  assert_true(output.images.is_empty())
}

///|
async test "image reports missing paths directories invalid bytes and oversize files" {
  let root = @fs.tmpdir(prefix="openseek-image-errors-")
  defer @fs.remove(root, recursive=true)
  let valid_png = @fs.read_binary("deepseek/client/testdata/two-colors.png")
  @fs.write_text("\{root}/invalid.png", "not an image")
  @fs.write_binary("\{root}/header-only.png", b"\x89PNG\r\n\x1a\n")
  @fs.write_binary(
    "\{root}/truncated.png",
    valid_png[:valid_png.length() - 12].to_owned(),
  )
  @fs.write_binary(
    "\{root}/large.png",
    Bytes::make(20 * 1024 * 1024 + 1, b'\x00'),
  )
  let tools = @agent_tool.Tools([@image.definition(workspace_root=root)])
  tools.set_image_input_supported(true)
  for
    path in [
      "missing.png", ".", "invalid.png", "header-only.png", "truncated.png", "large.png",
      " ",
    ] {
    let action = @agent_tool.execute_tool_call(
      @agent_tool.AgentToolCall::from_arguments("image", { "path": path }),
      tools,
    )
    guard action is Respond(output) else { fail("expected failure response") }
    assert_true(output.is_error, msg=path)
    assert_true(output.images.is_empty())
  }
}
