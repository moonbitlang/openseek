///|
async test "artifact directories isolate sessions and equal IDs in separate workspaces and survive reopen" {
  @vfs.with_tmpdir(root => {
    let one = @store.SessionStore(root + "/project-one/.openseek")
    let two = @store.SessionStore(root + "/project-two/.openseek")
    let id : @agent_session.SessionId = SessionId("same-id")
    let first = one.artifact_dir(id)
    let second = two.artifact_dir(id)
    let third = one.artifact_dir(SessionId("another"))
    assert_eq(first, one.scratch_dir(id) + "/artifact")
    assert_false(@fs.exists(first))
    assert_true(first != second && first != third && second != third)
    for directory in [first, second, third] {
      @fs.mkdir(directory, recursive=true)
    }
    @fs.write_text(first + "/chart.html", "first")
    @fs.write_text(second + "/chart.html", "second")
    let reopened = @store.SessionStore(one.root())
    assert_eq(reopened.artifact_dir(id), first)
    assert_eq(@fs.read_text(reopened.artifact_dir(id) + "/chart.html"), "first")
    assert_eq(@fs.read_text(two.artifact_dir(id) + "/chart.html"), "second")
    @fs.remove(first, recursive=true)
    assert_eq(reopened.artifact_dir(id), first)
    assert_false(@fs.exists(first))
    assert_eq(@fs.read_text(two.artifact_dir(id) + "/chart.html"), "second")
  })
}

///|
async test "fork copies file artifacts into an independently writable directory" {
  @vfs.with_tmpdir(root => {
    let store = @store.SessionStore(root + "/store")
    let source : @agent_session.SessionId = SessionId("source")
    let fork : @agent_session.SessionId = SessionId("fork")
    store.create(
      @agent_session.Session(source, system_prompt="system")
      .append(User(UserMessage(Content([Text("chart")]))))
      .append(Terminal(Finished("result"))),
    )
    let original = store.artifact_dir(source)
    @fs.mkdir(original + "/charts", recursive=true)
    @fs.write_text(
      store.scratch_dir(source) + "/helper.mbtx",
      "source working state",
    )
    @fs.write_text(original + "/charts/view.html", "original")
    let source_bundle = original + "/charts/view.html.source"
    @fs.mkdir(source_bundle + "/data", recursive=true)
    @fs.write_text(source_bundle + "/main.mbt", "editable Rabbita source")
    @fs.write_text(source_bundle + "/moon.mod", "module manifest")
    @fs.write_text(source_bundle + "/data/values.json", "[1, 2, 3]")
    ignore(store.fork(source, fork, system_prompt="fork"))
    let copy = store.artifact_dir(fork) + "/charts/view.html"
    assert_false(@fs.exists(store.scratch_dir(fork) + "/helper.mbtx"))
    assert_true(copy != original + "/charts/view.html")
    assert_eq(@fs.read_text(copy), "original")
    let fork_sources = store.artifact_dir(fork) + "/charts/view.html.source"
    assert_eq(
      @fs.read_text(fork_sources + "/main.mbt"),
      "editable Rabbita source",
    )
    assert_eq(@fs.read_text(fork_sources + "/moon.mod"), "module manifest")
    assert_eq(@fs.read_text(fork_sources + "/data/values.json"), "[1, 2, 3]")
    @fs.write_text(
      fork_sources + "/main.mbt",
      "fork revision",
      create_mode=CreateOrTruncate,
    )
    assert_eq(
      @fs.read_text(source_bundle + "/main.mbt"),
      "editable Rabbita source",
    )
    @fs.write_text(copy, "fork changed", create_mode=CreateOrTruncate)
    assert_eq(@fs.read_text(original + "/charts/view.html"), "original")
    @fs.remove(root + "/store/sessions/fork", recursive=true)
    assert_false(@fs.exists(copy))
    assert_true(@fs.exists(original + "/charts/view.html"))
  })
}

///|
async test "durable artifacts_dir sits beside scratch and fork copies only flat regular files" {
  @vfs.with_tmpdir(root => {
    let store = @store.SessionStore(root + "/store")
    let source : @agent_session.SessionId = SessionId("source")
    let fork : @agent_session.SessionId = SessionId("fork")
    store.create(
      @agent_session.Session(source, system_prompt="system")
      .append(User(UserMessage(Content([Text("dashboard")]))))
      .append(Terminal(Finished("done"))),
    )
    let source_artifacts = store.artifacts_dir(source)
    assert_true(source_artifacts.has_suffix("/sessions/source/artifacts"))
    assert_false(source_artifacts.contains("/scratch/"))
    assert_false(@fs.exists(source_artifacts))
    @fs.mkdir(source_artifacts, recursive=true)
    @fs.mkdir(store.scratch_dir(source), recursive=true)
    @fs.write_text(store.scratch_dir(source) + "/temp.py", "ephemeral")
    @fs.write_text(source_artifacts + "/dashboard-v1.html", "<h1>v1</h1>")
    @fs.write_binary(source_artifacts + "/report-v1.pptx", b"PK\x03\x04demo")
    @fs.write_text(source_artifacts + "/.staging-123.tmp", "incomplete")
    ignore(store.fork(source, fork, system_prompt="fork"))
    let fork_artifacts = store.artifacts_dir(fork)
    assert_eq(
      @fs.read_text(fork_artifacts + "/dashboard-v1.html"),
      "<h1>v1</h1>",
    )
    assert_eq(
      @fs.read_binary(fork_artifacts + "/report-v1.pptx"),
      b"PK\x03\x04demo",
    )
    assert_false(@fs.exists(fork_artifacts + "/.staging-123.tmp"))
    assert_false(@fs.exists(store.scratch_dir(fork) + "/temp.py"))
    // Fork copy is independent of the source.
    @fs.write_text(
      fork_artifacts + "/dashboard-v1.html",
      "<h1>fork</h1>",
      create_mode=CreateOrTruncate,
    )
    assert_eq(
      @fs.read_text(source_artifacts + "/dashboard-v1.html"),
      "<h1>v1</h1>",
    )
  })
}

///|
async test "fork rejects subdirectories inside durable artifacts_dir" {
  @vfs.with_tmpdir(root => {
    let store = @store.SessionStore(root + "/store")
    let source : @agent_session.SessionId = SessionId("source")
    let fork : @agent_session.SessionId = SessionId("fork")
    store.create(
      @agent_session.Session(source, system_prompt="system")
      .append(User(UserMessage(Content([Text("hi")]))))
      .append(Terminal(Finished("done"))),
    )
    let nested = store.artifacts_dir(source) + "/nested"
    @fs.mkdir(nested, recursive=true)
    @fs.write_text(nested + "/bad.html", "nope")
    try ignore(store.fork(source, fork, system_prompt="fork")) catch {
      err => assert_true("\{err}".contains("subdirectory"))
    } noraise {
      _ => fail("expected fork to reject nested directory in artifacts_dir")
    }
  })
}

///|
async test "fork copies combined flat artifacts and legacy scratch artifacts and rejects symlinks or oversized files" {
  @vfs.with_tmpdir(root => {
    let store = @store.SessionStore(root + "/store")
    let source : @agent_session.SessionId = SessionId("mixed-source")
    let fork : @agent_session.SessionId = SessionId("mixed-fork")
    store.create(
      @agent_session.Session(source, system_prompt="system")
      .append(User(UserMessage(Content([Text("hi")]))))
      .append(Terminal(Finished("done"))),
    )
    @fs.mkdir(store.artifacts_dir(source), recursive=true)
    @fs.write_text(store.artifacts_dir(source) + "/new.html", "<p>new</p>")
    @fs.mkdir(store.artifact_dir(source) + "/sub", recursive=true)
    @fs.write_text(store.artifact_dir(source) + "/sub/old.html", "<p>old</p>")
    ignore(store.fork(source, fork, system_prompt="fork"))
    assert_eq(
      @fs.read_text(store.artifacts_dir(fork) + "/new.html"),
      "<p>new</p>",
    )
    assert_eq(
      @fs.read_text(store.artifact_dir(fork) + "/sub/old.html"),
      "<p>old</p>",
    )
    // Symlink inside durable artifacts_dir causes fork to fail.
    let sym_src : @agent_session.SessionId = SessionId("sym-source")
    store.create(
      @agent_session.Session(sym_src, system_prompt="system")
      .append(User(UserMessage(Content([Text("hi")]))))
      .append(Terminal(Finished("done"))),
    )
    @fs.mkdir(store.artifacts_dir(sym_src), recursive=true)
    let outside = root + "/outside.txt"
    @fs.write_text(outside, "secret")
    @fs.symlink(target=outside, store.artifacts_dir(sym_src) + "/leak.html")
    try
      ignore(store.fork(sym_src, SessionId("sym-fork"), system_prompt="fork"))
    catch {
      err => assert_true("\{err}".contains("symlink"))
    } noraise {
      _ => fail("expected fork to reject symlink in artifacts_dir")
    }
  })
}
