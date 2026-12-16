// Lightweight, host-owned schedules. Every execution is an independent CLI
// session. The UI polls snapshots; no renderer owns a timer or child process.
//
// Host processes of one user share a runtime directory, and so this store: a
// release build beside a development build, two windows of one build. Each
// keeps the state in memory, times the entries itself, and saves the whole
// state back, so two of them would start every due entry twice and erase each
// other's saves. The store therefore has one owner at a time — the first host
// to reach it, for as long as that process lives. Only the owner runs
// entries and writes the file. Every other host reads what the owner last
// saved and refuses changes, and takes over when the owner is gone.

///|
struct Schedules {
  manager : EngineManager
  directory : @pathx.Path?
  lock : @async.Mutex
  // This process's hold on the store: an exclusive lock on a file inside it,
  // kept open for the life of the process, so the operating system gives it
  // up however the process ends. `None` while another host owns the store,
  // or before this one has reached it.
  mut ownership : @fs.File?
  // The owner's view of the store. A host that does not own it caches
  // nothing: what it would remember is another process's to change.
  mut state : @protocol.SchedulesReply?
  processes : Map[String, @process.Process]
  stopped : Set[String]
}

///|
pub fn Schedules::Schedules(
  manager : EngineManager,
  runtime_dir : @pathx.Path?,
) -> Schedules {
  {
    manager,
    directory: runtime_dir.map(dir => dir.join("schedules")),
    lock: Mutex(),
    ownership: None,
    state: None,
    processes: Map([]),
    stopped: Set([]),
  }
}

///|
fn Schedules::directory(self : Schedules) -> @pathx.Path raise EngineError {
  match self.directory {
    Some(dir) => dir
    None =>
      raise EngineError("Local schedules need an available host data directory")
  }
}

///|
// Caller holds the lock. Whether this process owns the store, claiming it
// when no running host does. A host that finds it taken asks again on its
// next call, which is how it takes over once the owner has exited.
async fn Schedules::owns(self : Schedules) -> Bool {
  if self.ownership is Some(_) {
    return true
  }
  let dir = self.directory()
  @fsx.ensure_dir(dir)
  let file = @fs.open(
    dir.join("owner.lock").to_string(),
    mode=ReadWrite,
    create_mode=OpenOrCreate,
  )
  errdefer file.close()
  guard file.try_lock(Exclusive) else {
    file.close()
    return false
  }
  self.ownership = Some(file)
  true
}

///|
// Only persisted v1 files use the old enabled/next_at pair. The old UI
// treated a disabled one-time schedule past its deadline as finished.
fn migrate_schedule_store(
  value : Json,
  now : Int64,
) -> @protocol.SchedulesReply raise {
  guard value is { "entries": Array(entries), .. } else {
    fail("Missing schedule entries")
  }
  for entry in entries {
    guard entry is Object(fields) && fields.get("spec") is Some(raw) else {
      fail("Invalid schedule entry")
    }
    fields["state"] = match fields.get("enabled") {
      Some(True) => {
        guard fields.get("next_at") is Some(deadline) else {
          fail("Missing schedule deadline")
        }
        { "kind": "active", "next_at": deadline }
      }
      Some(False) => {
        let spec : @protocol.ScheduleSpec = @json.from_json(raw)
        if spec.timing is Once(at) && at <= now {
          { "kind": "completed" }
        } else {
          { "kind": "paused", "reason": "manual" }
        }
      }
      _ => fail("Invalid schedule enabled flag")
    }
    if fields.get("skipped") is Some(String("automatic_folder_unavailable")) {
      fields["skipped"] = "workspace_unavailable"
    }
  }
  @json.from_json(value)
}

///|
// What the store's file says. Never treat corrupt/unreadable state as an
// empty list. The owner replaces the file by rename, so a host reading it
// without owning the store sees one complete save or the other.
async fn Schedules::read(self : Schedules) -> @protocol.SchedulesReply {
  let dir = self.directory()
  @fsx.ensure_dir(dir)
  match @fsx.read_text_if_exists(dir.join("schedules.json")) {
    None => { entries: [], runs: [], }
    Some(text) => {
      let json = @json.parse(text)
      match json {
        { "version": 1, "state": value, .. } =>
          migrate_schedule_store(value, @async.now())
        { "version": 2, "state": value, .. } => @json.from_json(value)
        _ => raise EngineError("Unsupported schedule store version")
      }
    }
  }
}

///|
// Caller holds the lock and owns the store. The first load after taking
// ownership settles what the previous owner left behind: runs it was still
// executing are over, and deadlines that passed while nobody owned the store
// are skipped rather than replayed.
async fn Schedules::load(self : Schedules) -> @protocol.SchedulesReply {
  if self.state is Some(state) {
    return state
  }
  let recovered = @schedules.recover(self.read(), @async.now())
  self.commit(recovered)
  recovered
}

///|
async fn Schedules::commit(
  self : Schedules,
  state : @protocol.SchedulesReply,
) -> Unit {
  let json : Json = { "version": 2, "state": state.to_json() }
  @openseek/atomic_file.write_text_atomic(
    self.directory().join("schedules.json").to_string(),
    json.stringify(),
    permission=0o600,
  )
  self.state = Some(state)
}

///|
pub async fn Schedules::list(self : Schedules) -> @protocol.SchedulesReply {
  self.lock.acquire()
  defer self.lock.release()
  if self.owns() {
    self.load()
  } else {
    // Another host's schedules, as it last saved them. Reading must not
    // recover or write: that would end the owner's running entries on disk.
    self.read()
  }
}

///|
/// Save a schedule. A change the user can correct (another host owns the
/// store, the project is detached, the time has passed) is refused with a
/// reason; failing to read or save the store raises.
pub async fn Schedules::save(
  self : Schedules,
  payload : @protocol.ScheduleSavePayload,
) -> @protocol.ScheduleChangeReply {
  @async.protect_from_cancel(() => {
    self.lock.acquire()
    defer self.lock.release()
    guard self.owns() else { return Refused(ForeignOwner) }
    let state = self.load()
    // Validate typed callers too, and resolve only registered project paths.
    let spec : @protocol.ScheduleSpec = @json.from_json(payload.spec.to_json())
    if spec.workspace is Some(workspace) {
      let path = @pathx.Absolute::parse_resource_path(workspace)
      guard self.manager.workspaces.registered_dir(path) is Some(_) else {
        return Refused(UnattachedProject)
      }
    }
    let result = @schedules.save(state, payload, @async.now(), @uuid.mint)
    if result is Changed(next) {
      self.commit(next)
    }
    result
  })
}

///|
/// Apply a user action to a schedule, refusing it with a reason when the
/// schedule's state does not allow it.
pub async fn Schedules::action(
  self : Schedules,
  payload : @protocol.ScheduleActionPayload,
) -> @protocol.ScheduleChangeReply {
  @async.protect_from_cancel(() => {
    self.lock.acquire()
    defer self.lock.release()
    guard self.owns() else { return Refused(ForeignOwner) }
    let state = self.load()
    let result = @schedules.action(state, payload, @async.now(), id => {
      self.stopped.insert(id)
      if self.processes.get(id) is Some(process) {
        process.cancel()
      }
    })
    // Stop changes no persisted fields. The worker settles the run on exit.
    if result is Changed(next) && payload.action != Stop {
      self.commit(next)
    }
    result
  })
}

///|
// Only the host's primary app-lifetime group starts this loop. Sleep and
// application downtime never accumulate executions to replay on the next tick.
pub async fn Schedules::run(
  self : Schedules,
  on_run_changed~ : (@protocol.ScheduleRun) -> Unit,
  sink~ : EventSink,
  on_workspaces~ : (Array[String]) -> Unit,
) -> Unit {
  @async.with_task_group(group => {
    for ;; {
      let launches = self.take_due() catch {
        error => {
          if @xlog.warn() is Some(event) {
            event
            ..write_object_begin()
            ..write_object_field("event", "schedules_unavailable")
            ..write_object_field("message", "\{error}")
            .write_object_end()
          }
          @async.sleep(5000)
          continue
        }
      }
      for (entry, run) in launches {
        on_run_changed(run)
        group.spawn_bg(() => {
          self.execute(
            entry,
            run,
            on_finished=on_run_changed,
            sink~,
            on_workspaces~,
          )
        })
      }
      @async.sleep(1000)
    }
  })
}

///|
async fn Schedules::take_due(
  self : Schedules,
  at? : Int64,
  resolve_workspace? : (@protocol.ScheduleEntry) -> String raise,
) -> Array[(@protocol.ScheduleEntry, @protocol.ScheduleRun)] {
  @async.protect_from_cancel(() => {
    self.lock.acquire()
    defer self.lock.release()
    // Only the owner starts entries; every other host's loop idles here
    // until the store is free.
    guard self.owns() else { return [] }
    let state = self.load()
    let now = at.unwrap_or_else(@async.now)
    let launches : Array[(@protocol.ScheduleEntry, @protocol.ScheduleRun)] = []
    let next = @schedules.take_due(state, now, entry => {
      let workspace = try {
        match resolve_workspace {
          Some(resolve) => resolve(entry)
          None => schedule_run_workspace(self.manager.workspaces, entry)
        }
      } catch {
        error => {
          if @xlog.warn() is Some(event) {
            event
            ..write_object_begin()
            ..write_object_field(
              "event", "schedule_automatic_folder_unavailable",
            )
            ..write_object_field("schedule", entry.id)
            ..write_object_field("message", "\{error}")
            .write_object_end()
          }
          return false
        }
      }
      let id = @uuid.mint()
      let run : @protocol.ScheduleRun = {
        id,
        schedule_id: entry.id,
        name: entry.spec.name,
        workspace,
        session: "scheduled-\{id}",
        started_at: now,
        finished_at: None,
        status: Running,
        log_path: Some(self.directory().join("\{id}.log").to_string()),
      }
      launches.push((entry, run))
      true
    })
    if next is Some(updated) {
      self.commit({
        ..updated,
        runs: [..state.runs, ..launches.map(pair => pair.1)],
      })
    }
    launches
  })
}

///|
/// The directory a run of `entry` works in: its attached project, or the
/// automatic folder the host keeps for it under the user's home.
fn schedule_run_workspace(
  workspaces : @workspaces.Registry,
  entry : @protocol.ScheduleEntry,
) -> String raise {
  schedule_run_workspace_in(workspaces.home_dir(), entry)
}

///|
fn schedule_run_workspace_in(
  home : @pathx.Path?,
  entry : @protocol.ScheduleEntry,
) -> String raise {
  if entry.spec.workspace is Some(workspace) {
    return workspace
  }
  guard home is Some(home) else {
    raise EngineError("Automatic tasks need an available home directory")
  }
  home
  .join("OpenSeek")
  .join("Scheduled")
  .join(entry.id)
  .resolve()
  .resource_path()
}
