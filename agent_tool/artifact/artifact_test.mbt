///|
async fn call_artifact(
  tool : @agent_tool.AgentToolDefinition,
  args : Json,
) -> @agent_tool.ToolOutput {
  let action = match tool.execute {
    Async(run) => run(args)
    Sync(run) => run(args)
  }
  match action {
    Respond(output) => output
    _ => fail("expected Respond from artifact tool")
  }
}

///|
async test "artifact publish inline HTML, list, read, and immutability" {
  @vfs.with_tmpdir(root => {
    let ws = root + "/workspace"
    let scratch = root + "/scratch"
    let artifacts = root + "/artifacts"
    @fs.mkdir(ws)
    let tool = @artifact.definition(
      artifacts_dir=artifacts,
      workspace_root=ws,
      scratch_dir=scratch,
    )
    // list does not materialize an empty artifacts directory.
    let empty = call_artifact(tool, { "action": "list" })
    assert_false(empty.is_error)
    assert_false(@fs.exists(artifacts))
    // publish inline HTML directly without touching scratch.
    let html = "<!doctype html><html><body><h1>Demo</h1></body></html>"
    let published = call_artifact(tool, {
      "action": "publish",
      "name": "demo-v1.html",
      "content": html,
    })
    assert_false(published.is_error, msg=published.content)
    assert_true(published.content.contains("```openseek-file artifact"))
    assert_true(published.content.contains("artifact/demo-v1.html"))
    assert_eq(@fs.read_text(artifacts + "/demo-v1.html"), html)
    // Re-publishing the same filename is refused (immutable).
    let dup = call_artifact(tool, {
      "action": "publish",
      "name": "demo-v1.html",
      "content": "<h1>overwrite</h1>",
    })
    assert_true(dup.is_error)
    assert_true(dup.content.contains("already exists"))
    assert_eq(@fs.read_text(artifacts + "/demo-v1.html"), html)
    // read returns exact published text.
    let read = call_artifact(tool, { "action": "read", "name": "demo-v1.html" })
    assert_false(read.is_error, msg=read.content)
    assert_eq(read.content, html)
    // list reports the published artifact without hidden staging files.
    let listed = call_artifact(tool, { "action": "list" })
    assert_false(listed.is_error)
    assert_true(listed.content.contains("artifact/demo-v1.html"))
    assert_eq(@fs.readdir(artifacts, include_hidden=true), ["demo-v1.html"])
  })
}

///|
async test "artifact publish from_path supports binary files and copy_to_scratch roundtrip" {
  @vfs.with_tmpdir(root => {
    let ws = root + "/workspace"
    let scratch = root + "/scratch"
    let artifacts = root + "/artifacts"
    @fs.mkdir(ws)
    @fs.mkdir(scratch)
    let deck_bytes = b"PK\x03\x04\xff\x00pptx-binary-payload"
    @fs.write_binary(scratch + "/build-deck.pptx", deck_bytes)
    let tool = @artifact.definition(
      artifacts_dir=artifacts,
      workspace_root=ws,
      scratch_dir=scratch,
    )
    let published = call_artifact(tool, {
      "action": "publish",
      "name": "deck-v1.pptx",
      "from_path": scratch + "/build-deck.pptx",
    })
    assert_false(published.is_error, msg=published.content)
    // Non-HTML/SVG uses plain openseek-file card fence, not inline artifact.
    assert_true(
      published.content.contains("```openseek-file\nartifact/deck-v1.pptx\n```"),
    )
    assert_false(published.content.contains("openseek-file artifact"))
    assert_eq(@fs.read_binary(artifacts + "/deck-v1.pptx"), deck_bytes)
    // read rejects binary content with guidance toward copy_to_scratch.
    let read_bin = call_artifact(tool, {
      "action": "read",
      "name": "deck-v1.pptx",
    })
    assert_true(read_bin.is_error)
    assert_true(read_bin.content.contains("copy_to_scratch"))
    // copy_to_scratch stages the binary back into scratch safely.
    let staged = call_artifact(tool, {
      "action": "copy_to_scratch",
      "name": "deck-v1.pptx",
      "dest": "edit/deck.pptx",
    })
    assert_false(staged.is_error, msg=staged.content)
    assert_eq(@fs.read_binary(scratch + "/edit/deck.pptx"), deck_bytes)
    // Refuses overwrite by default; succeeds with overwrite=true.
    let blocked = call_artifact(tool, {
      "action": "copy_to_scratch",
      "name": "deck-v1.pptx",
      "dest": "edit/deck.pptx",
    })
    assert_true(blocked.is_error)
    let allowed = call_artifact(tool, {
      "action": "copy_to_scratch",
      "name": "deck-v1.pptx",
      "dest": "edit/deck.pptx",
      "overwrite": true,
    })
    assert_false(allowed.is_error, msg=allowed.content)
  })
}

///|
async test "artifact rejects invalid names, symlinks, outside sources, and scratch escapes" {
  @vfs.with_tmpdir(root => {
    let ws = root + "/workspace"
    let scratch = root + "/scratch"
    let artifacts = root + "/artifacts"
    let outside = root + "/secret.txt"
    @fs.mkdir(ws)
    @fs.mkdir(scratch)
    @fs.write_text(outside, "top-secret")
    let tool = @artifact.definition(
      artifacts_dir=artifacts,
      workspace_root=ws,
      scratch_dir=scratch,
    )
    for
      bad_name in [
        "", " ", "a/b.html", "a\\b.html", "..", ".hidden.html", "trailing.", "CON.html",
        "nul", "bad:name.svg", " leading.html",
      ] {
      let res = call_artifact(tool, {
        "action": "publish",
        "name": bad_name,
        "content": "x",
      })
      assert_true(res.is_error, msg="expected rejection for '\{bad_name}'")
    }
    // Reject from_path outside workspace and scratch — and leave no empty artifacts dir.
    let leak = call_artifact(tool, {
      "action": "publish",
      "name": "leak.txt",
      "from_path": outside,
    })
    assert_true(leak.is_error)
    assert_false(@fs.exists(artifacts))
    // Reject symlink inside scratch pointing outside.
    @fs.symlink(target=outside, scratch + "/link.txt")
    let sym_leak = call_artifact(tool, {
      "action": "publish",
      "name": "sym.txt",
      "from_path": scratch + "/link.txt",
    })
    assert_true(sym_leak.is_error)
    assert_false(@fs.exists(artifacts))
    // Publish a valid file then reject from_path pointing inside artifacts_dir itself.
    assert_false(
      call_artifact(tool, {
        "action": "publish",
        "name": "ok.svg",
        "content": "<svg/>",
      }).is_error,
    )
    let self_copy = call_artifact(tool, {
      "action": "publish",
      "name": "ok-v2.svg",
      "from_path": artifacts + "/ok.svg",
    })
    assert_true(self_copy.is_error)
    assert_true(self_copy.content.contains("not inside artifacts"))
    assert_true(
      call_artifact(tool, {
        "action": "copy_to_scratch",
        "name": "ok.svg",
        "dest": "../escape.svg",
      }).is_error,
    )
    @fs.symlink(target=root, scratch + "/escape-dir")
    assert_true(
      call_artifact(tool, {
        "action": "copy_to_scratch",
        "name": "ok.svg",
        "dest": "escape-dir/out.svg",
      }).is_error,
    )
  })
}

///|
async test "artifact enforces session file count quota" {
  @vfs.with_tmpdir(root => {
    let ws = root + "/workspace"
    let artifacts = root + "/artifacts"
    @fs.mkdir(ws)
    let tool = @artifact.definition(artifacts_dir=artifacts, workspace_root=ws)
    for i in 0..<@artifact.MaxSessionArtifactFiles {
      let res = call_artifact(tool, {
        "action": "publish",
        "name": "file-\{i}.txt",
        "content": "ok",
      })
      assert_false(res.is_error, msg=res.content)
    }
    let over = call_artifact(tool, {
      "action": "publish",
      "name": "file-overflow.txt",
      "content": "too many",
    })
    assert_true(over.is_error)
    assert_true(over.content.contains("count limit"))
  })
}
