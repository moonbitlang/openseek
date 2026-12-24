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
