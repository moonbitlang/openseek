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
    assert_false(published.content.contains("openseek-file view"))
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
    assert_true(published.content.contains("openseek-file view"))
    // Unsupported binary / legacy Office / OpenDocument / archive artifacts do not advertise openseek-file view;
    // raster images do.
    for
      excluded in [
        "raw.bin", "pack.zip", "old.doc", "sheet.ods", "doc.odt", "deck.odp", "note.rtf",
      ] {
      let excluded_path = scratch + "/\{excluded}"
      @fs.write_binary(excluded_path, b"\x00\x01\x02\x03")
      let pub_excluded = call_artifact(tool, {
        "action": "publish",
        "name": excluded,
        "from_path": excluded_path,
      })
      assert_false(pub_excluded.is_error, msg=pub_excluded.content)
      assert_false(
        pub_excluded.content.contains("openseek-file view"),
        msg="unexpected view hint for \{excluded}",
      )
    }
    let png_path = scratch + "/chart.png"
    @fs.write_binary(png_path, b"\x89PNG\r\n\x1a\n")
    let pub_png = call_artifact(tool, {
      "action": "publish",
      "name": "chart.png",
      "from_path": png_path,
    })
    assert_false(pub_png.is_error, msg=pub_png.content)
    assert_true(pub_png.content.contains("openseek-file view"))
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

///|
async test "artifact rejects case collisions, portable-unsafe names, and scrubs host paths" {
  @vfs.with_tmpdir(root => {
    let ws = root + "/workspace"
    let scratch = root + "/scratch"
    let artifacts = root + "/secret-host-artifacts"
    @fs.mkdir(ws)
    let tool = @artifact.definition(
      artifacts_dir=artifacts,
      workspace_root=ws,
      scratch_dir=scratch,
    )
    // Extended Windows reserved names, unsafe chars, DEL, and UTF-8 > 128B CJK are rejected.
    for
      bad in [
        "a<b.html",
        "a>b.html",
        "a\"b.html",
        "a|b.html",
        "a?b.html",
        "a*b.html",
        "bad\u{7f}.html",
        "NUL .html",
        "CONIN$.txt",
        "CONOUT$.html",
        "COM¹.html",
        "LPT³.svg",
        "中".repeat(43),
      ] {
      let res = call_artifact(tool, {
        "action": "publish",
        "name": bad,
        "content": "x",
      })
      assert_true(res.is_error, msg="expected rejection for '\{bad}'")
    }
    // Failed publishes leave zero filesystem side effects.
    assert_false(@fs.exists(artifacts))
    // 126-byte UTF-8 CJK name and flat `target` are accepted.
    assert_false(
      call_artifact(tool, {
        "action": "publish",
        "name": "中".repeat(42),
        "content": "ok",
      }).is_error,
    )
    assert_false(
      call_artifact(tool, {
        "action": "publish",
        "name": "target",
        "content": "ok",
      }).is_error,
    )
    // ASCII case-insensitive collision is rejected even on case-sensitive FS.
    assert_false(
      call_artifact(tool, {
        "action": "publish",
        "name": "Dashboard-v1.html",
        "content": "<h1>v1</h1>",
      }).is_error,
    )
    let collision = call_artifact(tool, {
      "action": "publish",
      "name": "dashboard-v1.html",
      "content": "<h1>v2</h1>",
    })
    assert_true(collision.is_error)
    assert_true(
      collision.content.contains("already exists") ||
      collision.content.contains("conflicts with existing artifact"),
      msg=collision.content,
    )
    // list uses strict lexicographical order and ignores symlinks, subdirs, and dotfiles.
    @fs.mkdir(artifacts + "/nested-dir")
    @fs.write_text(artifacts + "/.hidden.tmp", "tmp")
    let outside = root + "/outside.txt"
    @fs.write_text(outside, "secret")
    @fs.symlink(target=outside, artifacts + "/sym.txt")
    let listed = call_artifact(tool, { "action": "list" })
    assert_false(listed.is_error, msg=listed.content)
    guard listed.data is Some({ "artifacts": Array(rows), .. }) else {
      fail("expected structured list data")
    }
    let names = rows.map(row => {
      match row {
        { "name": String(name), .. } => name
        _ => ""
      }
    })
    assert_eq(names, ["Dashboard-v1.html", "target", "中".repeat(42)])
    // read and copy_to_scratch reject symlinked entries inside artifacts_dir.
    assert_true(
      call_artifact(tool, { "action": "read", "name": "sym.txt" }).is_error,
    )
    assert_true(
      call_artifact(tool, { "action": "copy_to_scratch", "name": "sym.txt" }).is_error,
    )
    // copy_to_scratch rejects .git/.worktrees/reserved dests BEFORE creating scratch.
    for bad_dest in [".git/config", ".worktrees/a", "sub/NUL .txt", "a<b.txt"] {
      let res = call_artifact(tool, {
        "action": "copy_to_scratch",
        "name": "Dashboard-v1.html",
        "dest": bad_dest,
      })
      assert_true(res.is_error, msg="expected dest rejection for \{bad_dest}")
    }
    assert_false(@fs.exists(scratch))
    // OS errors never leak the physical artifacts_dir path.
    let blocked_dir = root + "/not-a-dir-secret-path"
    @fs.write_text(blocked_dir, "file, not dir")
    let bad_tool = @artifact.definition(
      artifacts_dir=blocked_dir,
      workspace_root=ws,
    )
    let err = call_artifact(bad_tool, {
      "action": "publish",
      "name": "a.html",
      "content": "<p>x</p>",
    })
    assert_true(err.is_error)
    assert_false(
      err.content.contains("not-a-dir-secret-path"),
      msg="error leaked physical artifacts_dir: \{err.content}",
    )
  })
}

///|
async test "artifact enforces 20 MiB single-file, 64 MiB total, 8 MiB inline, and 1 MiB read bounds" {
  @vfs.with_tmpdir(root => {
    let ws = root + "/workspace"
    let scratch = root + "/scratch"
    let artifacts = root + "/artifacts"
    @fs.mkdir(ws)
    @fs.mkdir(scratch)
    let tool = @artifact.definition(
      artifacts_dir=artifacts,
      workspace_root=ws,
      scratch_dir=scratch,
    )
    // 1 MiB + 1 text artifact publishes cleanly, but read() rejects with copy_to_scratch guidance.
    let over_read = "a".repeat(@artifact.MaxArtifactReadBytes + 1)
    let pub_text = call_artifact(tool, {
      "action": "publish",
      "name": "big.txt",
      "content": over_read,
    })
    assert_false(pub_text.is_error, msg=pub_text.content)
    let read_over = call_artifact(tool, { "action": "read", "name": "big.txt" })
    assert_true(read_over.is_error)
    assert_true(read_over.content.contains("1 MiB"))
    assert_true(read_over.content.contains("copy_to_scratch"))
    // 8 MiB + 1 HTML publishes cleanly with inline_preview=false and plain openseek-file fence.
    let over_inline_path = scratch + "/large.html"
    let over_inline_bytes = Bytes::make(
      @artifact.InlinePreviewLimitBytes + 1,
      b'x',
    )
    @fs.write_binary(over_inline_path, over_inline_bytes)
    let pub_html = call_artifact(tool, {
      "action": "publish",
      "name": "large.html",
      "from_path": over_inline_path,
    })
    assert_false(pub_html.is_error, msg=pub_html.content)
    assert_true(
      pub_html.content.contains("```openseek-file\nartifact/large.html\n```"),
    )
    assert_false(pub_html.content.contains("openseek-file artifact"))
    assert_false(pub_html.content.contains("openseek-file view"))
    assert_true(pub_html.data is Some({ "inline_preview": False, .. }))
    // 20 MiB + 1 single file is rejected.
    let over_single_path = scratch + "/huge.bin"
    @fs.write_binary(
      over_single_path,
      Bytes::make(@artifact.MaxArtifactFileBytes + 1, b'y'),
    )
    let pub_huge = call_artifact(tool, {
      "action": "publish",
      "name": "huge.bin",
      "from_path": over_single_path,
    })
    assert_true(pub_huge.is_error)
    assert_true(
      pub_huge.content.contains("limit") || pub_huge.content.contains("20 MiB"),
      msg=pub_huge.content,
    )
    // 64 MiB session total cap: already used ~9 MiB; adding three 19 MiB files exceeds 64 MiB on the 3rd.
    let chunk_path = scratch + "/chunk19.bin"
    @fs.write_binary(chunk_path, Bytes::make(19 * 1024 * 1024, b'z'))
    assert_false(
      call_artifact(tool, {
        "action": "publish",
        "name": "part-1.bin",
        "from_path": chunk_path,
      }).is_error,
    )
    assert_false(
      call_artifact(tool, {
        "action": "publish",
        "name": "part-2.bin",
        "from_path": chunk_path,
      }).is_error,
    )
    let over_total = call_artifact(tool, {
      "action": "publish",
      "name": "part-3.bin",
      "from_path": chunk_path,
    })
    assert_true(over_total.is_error)
    assert_true(over_total.content.contains("64 MiB"))
  })
}

///|
async test "artifact tool scrubs trailing-slash artifacts_dir and ancestor mkdir errors" {
  @vfs.with_tmpdir(dir => {
    let ws = dir + "/ws"
    @fs.mkdir(ws)
    // Make an ancestor path a regular file so recursive mkdir fails on the
    // shorter ancestor path (not on artifacts_dir itself).
    let blocked_ancestor = dir + "/secret-host-ancestor"
    @fs.write_text(blocked_ancestor, "not a dir", create_mode=CreateOrTruncate)
    let trailing_artifacts = blocked_ancestor + "/sessions/s1/artifacts/"
    let tool = @artifact.definition(
      artifacts_dir=trailing_artifacts,
      workspace_root=ws,
    )
    let res = call_artifact(tool, {
      "action": "publish",
      "name": "a.html",
      "content": "<p>hi</p>",
    })
    assert_true(res.is_error)
    assert_false(res.content.contains("secret-host-ancestor"), msg=res.content)
    assert_false(res.content.contains(blocked_ancestor), msg=res.content)
  })
}

///|
async test "artifact tool handles trailing-slash artifacts_dir and scratch_dir cleanly and still rejects symlinks" {
  @vfs.with_tmpdir(dir => {
    let ws = dir + "/ws"
    @fs.mkdir(ws)
    // Positive: trailing slash on both unmaterialized parent (`out/artifacts/`)
    // and unmaterialized `scratch/` succeeds on first publish, list, read, and copy_to_scratch.
    let trailing_artifacts = dir + "/out/artifacts/"
    let trailing_scratch = dir + "/out/scratch/"
    let tool = @artifact.definition(
      artifacts_dir=trailing_artifacts,
      workspace_root=ws,
      scratch_dir=trailing_scratch,
    )
    let pub_res = call_artifact(tool, {
      "action": "publish",
      "name": "ok.html",
      "content": "<p>ok</p>",
    })
    assert_false(pub_res.is_error, msg=pub_res.content)
    let read_res = call_artifact(tool, { "action": "read", "name": "ok.html" })
    assert_false(read_res.is_error, msg=read_res.content)
    assert_eq(read_res.content, "<p>ok</p>")
    let copy_res = call_artifact(tool, {
      "action": "copy_to_scratch",
      "name": "ok.html",
      "dest": "staged/ok.html",
    })
    assert_false(copy_res.is_error, msg=copy_res.content)
    assert_eq(@fs.read_text(dir + "/out/scratch/staged/ok.html"), "<p>ok</p>")

    // Negative: trailing slash on a symlinked artifacts_dir must NOT bypass lstat symlink rejection.
    let outside = dir + "/outside"
    @fs.mkdir(outside)
    @fs.write_text(
      outside + "/secret.html",
      "<p>secret</p>",
      create_mode=CreateOrTruncate,
    )
    let linked_artifacts = dir + "/linked-artifacts"
    @fs.symlink(target=outside, linked_artifacts)
    let linked_tool = @artifact.definition(
      artifacts_dir=linked_artifacts + "/",
      workspace_root=ws,
    )
    let list_linked = call_artifact(linked_tool, { "action": "list" })
    assert_true(list_linked.is_error)
    assert_true(
      list_linked.content.contains("not a regular directory"),
      msg=list_linked.content,
    )
    let pub_linked = call_artifact(linked_tool, {
      "action": "publish",
      "name": "evil.html",
      "content": "<p>evil</p>",
    })
    assert_true(pub_linked.is_error)
    assert_false(@fs.exists(outside + "/evil.html"))
  })
}
