///|
async test "watch activation fails through its request and can be retried" {
  @async.with_task_group(group => {
    let dir = @fs.tmpdir(prefix="openseek-fs-watch-restart-")
    group.add_defer(() => {
      @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
    })
    let file = "\{dir}/not-a-directory"
    @fs.write_text(file, "", create_mode=CreateOrTruncate)
    let actor = Watcher()
    let pushes : @async.Queue[@protocol.Notification] = Queue(kind=Blocking(2))
    group.spawn_bg(() => actor.run(push => pushes.put(push)))
    let rejected = try {
      actor.watch({
        path: file,
        files: [],
        directories: [],
        recursive: Some(true),
        generation: "page-a:failed-1",
      })
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
    // Setup failure is synchronous request failure, not a baseline or an
    // asynchronous failure from a watcher that never became active.
    assert_true(pushes.try_get() is None)
    @fs.remove(file)
    @fs.mkdir(file)
    actor.watch({
      path: file,
      files: [],
      directories: [],
      recursive: Some(true),
      generation: "page-a:ready-2",
    })
    guard pushes.try_get() is Some(FsChanged(baseline)) else {
      fail("successful watch returned before its baseline")
    }
    assert_true(baseline.baseline)
    assert_eq(baseline.generation, "page-a:ready-2")
    group.return_immediately()
  })
}

///|
async test "only an identical generation retains its active watcher" {
  @async.with_task_group(group => {
    let dir = @fs.tmpdir(prefix="openseek-fs-watch-idempotent-")
    group.add_defer(() => {
      @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
    })
    let actor = Watcher()
    let pushes : @async.Queue[@protocol.Notification] = Queue(kind=Blocking(2))
    group.spawn_bg(() => actor.run(push => pushes.put(push)))
    let payload : @protocol.WatchWorkspacePayload = {
      path: dir,
      files: ["src/main.mbt"],
      directories: ["", "src"],
      recursive: Some(true),
      generation: "page-a:9",
    }
    actor.watch(payload)
    assert_true(pushes.try_get() is Some(FsChanged({ baseline: true, .. })))
    actor.watch(payload)
    // Repeating the exact accepted request does not replace the native
    // watcher or emit another baseline.
    assert_true(pushes.try_get() is None)
    actor.watch({
      ..payload,
      files: ["docs/guide.mbt"],
      directories: ["", "docs"],
      generation: "page-a:10",
    })
    // The recursive filter is equivalent, but a new concrete identity still
    // activates a replacement and closes its event gap with a baseline.
    guard pushes.try_get() is Some(FsChanged(replacement)) else {
      fail("new generation returned without a replacement baseline")
    }
    assert_true(replacement.baseline)
    assert_eq(replacement.generation, "page-a:10")
    group.return_immediately()
  })
}

///|
test "filesystem payloads carry absolute target paths" {
  let payload : @protocol.StatFilesPayload = @json.from_json({
    "paths": ["/work/project/a.mbt", "/work/project/src/b.mbt"],
  })
  assert_true(
    payload.paths == ["/work/project/a.mbt", "/work/project/src/b.mbt"],
  )
  let selected : @protocol.WatchWorkspacePayload = @json.from_json({
    "path": "/work/project",
    "files": ["src/main.mbt"],
    "directories": ["", "src"],
    "recursive": true,
    "generation": "page-a:7",
  })
  assert_eq(selected.files, ["src/main.mbt"])
  assert_eq(selected.directories, ["", "src"])
  assert_eq(selected.recursive, Some(true))
  assert_eq(selected.generation, "page-a:7")
  let legacy : @protocol.WatchWorkspacePayload = @json.from_json({
    "path": "/work/project",
    "files": [],
    "directories": [],
    "generation": "page-a:6",
  })
  assert_true(legacy.recursive is None)
}

///|
async test "file_signature reads a missing path as absent, not as a failure" {
  assert_true(file_signature("/nonexistent/openseek-fs-watch-test") is Missing)
  // A path through a regular file fails with ENOTDIR rather than ENOENT and
  // is just as absent.
  let dir = @fs.tmpdir(prefix="openseek-file-signature-")
  defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
  @fs.write_binary("\{dir}/plain", b"x", create_mode=CreateOrTruncate)
  assert_true(file_signature("\{dir}/plain/child") is Missing)
  assert_true(file_signature("\{dir}/plain") is Present(_))
}
