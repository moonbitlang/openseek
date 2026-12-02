// The workspace file watcher behind the editor panel's live updates. Each
// client connection points its own actor at an absolute root through
// `fs.watch` (and parks it with `fs.unwatch`); the actor
// runs one recursive `@fs.Watcher` pruned to the file editor's current open
// files and listed directories. A `fs.watch` request succeeds only after the
// native watcher and its baseline are ready. It then pushes concrete
// `fs.changed` events back to that connection on every change, or an
// `fs.watch_failed` notification when an active watcher later stops.
// `Watcher` owns both the desired-root mailbox and the active watcher
// resource.

///|
/// One ordered actor request. Resolution happens inside the actor, after the
/// request reaches this mailbox, so a slow `watch(A)` can never land after a
/// later `unwatch` or `watch(B)`. The one-slot reply reports a workspace
/// path or activation error to the exact request task that asked.
priv enum FsWatchRequest {
  Watch(@protocol.WatchWorkspacePayload, reply~ : @async.Queue[Error?])
  Unwatch(reply~ : @async.Queue[Error?])
}

///|
/// The actor handle and its bounded mailbox. Every request has a reply, so
/// requests cannot be discarded: backpressure at 64 pending focus changes is
/// preferable to silently applying them out of order.
struct Watcher {
  requests : @async.Queue[FsWatchRequest]
}

///|
/// The parsed absolute watch root and its selected relative paths.
priv struct FsWatchTarget {
  root : @pathx.Absolute
  interest : @watch.WatchInterest
  // One concrete watcher identity. Replacements always receive a new token
  // and a new baseline, so late events and failures from the old instance are
  // stale at the frontend without a second identity.
  generation : String
  // Cleared before reporting a watcher failure, so an equivalent request that
  // races with that report rebuilds instead of acknowledging a dead watcher.
  alive : Ref[Bool]
}

///|
/// A target whose native watcher and initial filesystem snapshot both exist.
/// Keeping this as a separate type makes it impossible for the actor to reply
/// successfully with only a parsed target.
priv struct FsWatchActive {
  target : FsWatchTarget
  watcher : @watch.Watcher
}

///|
fn watch_interest(
  payload : @protocol.WatchWorkspacePayload,
) -> @watch.WatchInterest {
  WatchInterest(
    files=payload.files,
    directories=payload.directories,
    recursive=payload.recursive.unwrap_or(false),
  )
}

///|
/// A repeated request is idempotent only when it names the same concrete
/// generation and effective pruning rules. A different generation always
/// activates a replacement and emits its own baseline; renaming an active
/// watcher would otherwise lose events between the request and reply.
async fn FsWatchRequest::keeps_active_watcher(
  self : FsWatchRequest,
  target : FsWatchTarget,
) -> Bool {
  match self {
    Unwatch(..) => false
    Watch(payload, reply~) => {
      let root = @pathx.Absolute::parse_resource_path(payload.path) catch {
        error => {
          reply.put(Some(error))
          return true
        }
      }
      let interest = watch_interest(payload)
      if target.alive.val &&
        root == target.root &&
        interest == target.interest &&
        payload.generation == target.generation {
        reply.put(None)
        true
      } else {
        false
      }
    }
  }
}

///|
pub fn Watcher::Watcher() -> Watcher {
  { requests: Queue(kind=Blocking(64)), }
}

///|
/// Point the watcher at `payload.path`. The actor owns both path parsing and
/// watcher replacement; awaiting its reply gives requests
/// one observable order even though WebSocket request tasks run concurrently.
pub async fn Watcher::watch(
  self : Watcher,
  payload : @protocol.WatchWorkspacePayload,
) -> Unit {
  let reply : @async.Queue[Error?] = Queue(kind=Blocking(1))
  self.requests.put(Watch(payload, reply~))
  if reply.get() is Some(error) {
    raise error
  }
}

///|
/// Park the watcher — the editor panel closed with no tabs open.
pub async fn Watcher::unwatch(self : Watcher) -> Unit {
  let reply : @async.Queue[Error?] = Queue(kind=Blocking(1))
  self.requests.put(Unwatch(reply~))
  ignore(reply.get())
}

///|
/// Activate one ordered mailbox request. `Watch` replies only after the native
/// watcher has scanned its initial tree and the baseline has been emitted;
/// constructor failures return through this request instead of pretending an
/// active watcher later stopped.
async fn FsWatchRequest::activate(
  self : FsWatchRequest,
  emit : async (@protocol.Notification) -> Unit,
) -> FsWatchActive? {
  match self {
    Unwatch(reply~) => {
      reply.put(None)
      None
    }
    Watch(payload, reply~) => {
      let root = @pathx.Absolute::parse_resource_path(payload.path) catch {
        error => {
          reply.put(Some(error))
          return None
        }
      }
      let target : FsWatchTarget = {
        root,
        interest: watch_interest(payload),
        generation: payload.generation,
        alive: Ref(true),
      }
      let active = target.activate(emit) catch {
        error => {
          target.alive.val = false
          if @xlog.warn(category="filesystem") is Some(event) {
            event
            ..write_object_begin()
            ..write_object_field("event", "watch_activation_failed")
            ..write_object_field("root", target.root.to_string())
            ..write_object_field("error", "\{error}")
            .write_object_end()
          }
          reply.put(Some(error))
          return None
        }
      }
      reply.put(None)
      Some(active)
    }
  }
}

///|
/// Construct the native watcher and publish its baseline as one activation
/// step. If baseline delivery fails, close the resource before propagating the
/// request failure; callers can never observe a half-active target.
async fn FsWatchTarget::activate(
  self : FsWatchTarget,
  emit : async (@protocol.Notification) -> Unit,
) -> FsWatchActive {
  let watcher = @watch.Watcher::open(
    self.root.to_string(),
    interest=self.interest,
  )
  errdefer watcher.close()
  emit(
    FsChanged({
      root: self.root.resource_path(),
      baseline: true,
      events: [],
      generation: self.generation,
    }),
  )
  { target: self, watcher, }
}

///|
/// Forward concrete events from an already activated watcher until it stops
/// or the actor cancels it for an ordered replacement.
async fn FsWatchActive::watch(
  self : FsWatchActive,
  emit : async (@protocol.Notification) -> Unit,
) -> Unit {
  defer self.watcher.close()
  for ;; {
    let events = self.watcher.wait()
    emit(
      FsChanged({
        root: self.target.root.resource_path(),
        baseline: false,
        events,
        generation: self.target.generation,
      }),
    )
  }
}

///|
/// The actor loop: hold one watcher on the latest requested root, swapping when a
/// new request arrives. Activation happens in the actor before a watcher enters
/// this active state, so the request cannot race a later construction failure.
/// Each active watcher runs in a child task group whose body blocks on the next
/// request — `return_immediately` then cancels the blocked `wait`
/// deterministically (`Watcher::close` alone is not documented to wake it).
/// Runtime failures are logged and pushed to the file editor. Cancellation is
/// different: replacing or parking a watcher deliberately cancels the old
/// child, so that error must propagate and must not reach the UI.
pub async fn Watcher::run(
  self : Watcher,
  emit : async (@protocol.Notification) -> Unit,
) -> Unit {
  let mut active : FsWatchActive? = None
  // The request that replaces the active watcher, taken from the queue while
  // that watcher was still running.
  let mut pending : FsWatchRequest? = None
  for ;; {
    if pending is Some(request) {
      pending = None
      // Activate the replacement now. The native constructor and baseline
      // must both finish before this exact request task receives success.
      active = request.activate(emit)
      continue
    }
    guard active is Some(watcher) else {
      pending = Some(self.requests.get())
      continue
    }
    let target = watcher.target
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        watcher.watch(emit) catch {
          error => {
            target.alive.val = false
            let message = "File watching stopped: \{error}"
            if @xlog.warn(category="filesystem") is Some(event) {
              event
              ..write_object_begin()
              ..write_object_field("event", "watch_failed")
              ..write_object_field("root", target.root.to_string())
              ..write_object_field("error", "\{error}")
              .write_object_end()
            }
            emit(
              FsWatchFailed({
                root: target.root.resource_path(),
                message,
                generation: target.generation,
              }),
            )
          }
        }
        target.alive.val = false
      })
      for ;; {
        let next = self.requests.get()
        if next.keeps_active_watcher(target) {
          continue
        }
        pending = Some(next)
        break
      }
      group.return_immediately()
    })
  }
}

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
