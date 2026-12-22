///|
priv struct InFlight[T] {
  task : @async.Lazy[T]
  mut waiters : Int32
  mut detached : Bool
}

///|
fn[T] detach_in_flight(active : Ref[InFlight[T]?], entry : InFlight[T]) -> Unit {
  if !entry.detached {
    entry.detached = true
    active.val = None
  }
}

///|
/// An asynchronously loaded value cached after the first successful load.
/// Concurrent callers share one in-flight `@async.Lazy` task; failed or
/// cancelled attempts detach immediately so subsequent callers can retry while
/// preserving the original `T` and `Error` identity across MoonBit coroutines.
/// Derived views created with `map` share the underlying load and become
/// synchronously available through `try_get` as soon as the source resolves.
struct LazyModule[T] {
  try_get_fn : () -> T?
  get_fn : async () -> T
}

///|
/// Creates a module that is already resolved.
pub fn[T] LazyModule::ready(value : T) -> LazyModule[T] {
  { try_get_fn: () => Some(value), get_fn: () => value, }
}

///|
/// Creates a lazily loaded module driven by `load`.
pub fn[T] LazyModule::LazyModule(load : async () -> T) -> LazyModule[T] {
  let cached : Ref[T?] = Ref(None)
  let active : Ref[InFlight[T]?] = Ref(None)
  {
    try_get_fn: () => cached.val,
    get_fn: () => {
      if cached.val is Some(value) {
        return value
      }
      let entry = match active.val {
        Some(current) => current
        None => {
          let holder : Ref[InFlight[T]?] = Ref(None)
          let task = @async.Lazy(() => {
            defer (if holder.val is Some(entry) {
              detach_in_flight(active, entry)
            })
            let value = load()
            cached.val = Some(value)
            value
          })
          let entry : InFlight[T] = { task, waiters: 0, detached: false, }
          holder.val = Some(entry)
          // Publish the shared task before awaiting so concurrent coroutines
          // always join this attempt instead of starting duplicate loads.
          active.val = Some(entry)
          entry
        }
      }
      entry.waiters += 1
      defer {
        entry.waiters -= 1
        if entry.waiters == 0 {
          // Detach synchronously when the last waiter leaves (e.g. timeout or
          // cancellation) so an immediate retry never joins a cancelling task.
          detach_in_flight(active, entry)
        }
      }
      entry.task.wait()
    },
  }
}

///|
/// Returns the loaded value immediately if ready, without starting a load.
pub fn[T] LazyModule::try_get(self : LazyModule[T]) -> T? {
  (self.try_get_fn)()
}

///|
/// Returns the loaded value, starting and sharing one in-flight load if needed.
pub async fn[T] LazyModule::get(self : LazyModule[T]) -> T {
  (self.get_fn)()
}

///|
/// Projects a lazily loaded value into a derived `LazyModule[U]` that shares
/// the same underlying load. `f` runs at most once after `self` resolves.
pub fn[T, U] LazyModule::map(
  self : LazyModule[T],
  f : (T) -> U,
) -> LazyModule[U] {
  let cached : Ref[U?] = Ref(None)
  fn project(value : T) -> U {
    match cached.val {
      Some(projected) => projected
      None => {
        let projected = f(value)
        cached.val = Some(projected)
        projected
      }
    }
  }
  {
    try_get_fn: () => {
      if cached.val is Some(projected) {
        Some(projected)
      } else {
        self.try_get().map(project)
      }
    },
    get_fn: () => {
      if cached.val is Some(projected) {
        projected
      } else {
        project(self.get())
      }
    },
  }
}
