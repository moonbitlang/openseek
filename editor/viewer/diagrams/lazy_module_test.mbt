///|
suberror LoadFailed

///|
extern "js" fn js_defer_int(value : Int32) -> @js.Promise[Int32] =
  #| (value) => new Promise((resolve) => setTimeout(() => resolve(value), 0))

///|
extern "js" fn js_defer_fail() -> @js.Promise[Int32] =
  #| () => new Promise((_, reject) => setTimeout(() => reject(new Error("boom")), 0))

///|
async test "LazyModule::ready returns synchronously without loading" {
  let mod = @diagrams.LazyModule::ready(42)
  assert_eq(mod.try_get(), Some(42))
  assert_eq(mod.get(), 42)
}

///|
async test "LazyModule::new caches first success and shares in-flight loads" {
  let calls = Ref(0)
  let mod = @diagrams.LazyModule::new(() => {
    calls.val += 1
    js_defer_int(7).wait()
  })
  assert_eq(mod.try_get(), None)
  let p1 = @js.Promise::from_async(() => mod.get())
  let p2 = @js.Promise::from_async(() => mod.get())
  assert_eq(p1.wait(), 7)
  assert_eq(p2.wait(), 7)
  assert_eq(calls.val, 1)
  assert_eq(mod.try_get(), Some(7))
  assert_eq(mod.get(), 7)
  assert_eq(calls.val, 1)
}

///|
async test "LazyModule::new retries after a failed load" {
  let attempts = Ref(0)
  let mod = @diagrams.LazyModule::new(() => {
    attempts.val += 1
    if attempts.val == 1 {
      let _ = js_defer_fail().wait()
      raise LoadFailed
    }
    js_defer_int(99).wait()
  })
  let first : Int32? = Some(mod.get()) catch { _ => None }
  assert_eq(first, None)
  assert_eq(mod.try_get(), None)
  assert_eq(mod.get(), 99)
  assert_eq(mod.try_get(), Some(99))
  assert_eq(attempts.val, 2)
}

///|
async test "LazyModule::new retries after a synchronous load failure" {
  let attempts = Ref(0)
  let mod = @diagrams.LazyModule::new(() => {
    attempts.val += 1
    if attempts.val == 1 {
      raise LoadFailed
    }
    js_defer_int(123).wait()
  })
  let first : Int32? = Some(mod.get()) catch { _ => None }
  assert_eq(first, None)
  assert_eq(mod.try_get(), None)
  let p1 = @js.Promise::from_async(() => mod.get())
  let p2 = @js.Promise::from_async(() => mod.get())
  assert_eq(p1.wait(), 123)
  assert_eq(p2.wait(), 123)
  assert_eq(mod.try_get(), Some(123))
  assert_eq(attempts.val, 2)
}

///|
async test "LazyModule::map shares one load and resolves sibling try_get synchronously" {
  let loads = Ref(0)
  let maps_a = Ref(0)
  let maps_b = Ref(0)
  let base = @diagrams.LazyModule::new(() => {
    loads.val += 1
    if loads.val == 1 {
      raise LoadFailed
    }
    js_defer_int(10).wait()
  })
  let plus_one = base.map(n => {
    maps_a.val += 1
    n + 1
  })
  let doubled = base.map(n => {
    maps_b.val += 1
    n * 2
  })
  assert_eq(plus_one.try_get(), None)
  assert_eq(doubled.try_get(), None)
  let failed : Int32? = Some(plus_one.get()) catch { _ => None }
  assert_eq(failed, None)
  assert_eq(maps_a.val, 0)
  assert_eq(plus_one.get(), 11)
  assert_eq(loads.val, 2)
  assert_eq(maps_a.val, 1)
  // Sibling derived module is immediately ready without another load.
  assert_eq(doubled.try_get(), Some(20))
  assert_eq(doubled.get(), 20)
  assert_eq(loads.val, 2)
  assert_eq(maps_b.val, 1)
}

///|
async test "LazyModule::new shares one in-flight load across task group children" {
  let calls = Ref(0)
  let mod = @diagrams.LazyModule::new(() => {
    calls.val += 1
    js_defer_int(42).wait()
  })
  let mut first : Int32 = 0
  let mut second : Int32 = 0
  @async.with_task_group(group => {
    let t1 = group.spawn(() => mod.get())
    let t2 = group.spawn(() => mod.get())
    first = t1.wait()
    second = t2.wait()
  })
  assert_eq(calls.val, 1)
  assert_eq(first, 42)
  assert_eq(second, 42)
  assert_eq(mod.try_get(), Some(42))
}

///|
async test "LazyModule::new preserves MoonBit error variants across concurrent waiters and retries" {
  let attempts = Ref(0)
  let mod = @diagrams.LazyModule::new(() => {
    attempts.val += 1
    let _ = js_defer_int(1).wait()
    if attempts.val == 1 {
      raise LoadFailed
    }
    77
  })
  let errors : Array[Error] = []
  @async.with_task_group(group => {
    group.spawn_bg(() => errors.push(@test.expect_error_async(() => mod.get())))
    group.spawn_bg(() => errors.push(@test.expect_error_async(() => mod.get())))
  })
  assert_eq(attempts.val, 1)
  assert_eq(errors.length(), 2)
  for err in errors {
    assert_true(err is LoadFailed)
  }
  assert_eq(mod.try_get(), None)
  assert_eq(mod.get(), 77)
  assert_eq(attempts.val, 2)
}

///|
async test "LazyModule::new preserves thenable values without JS Promise assimilation" {
  let mod : @diagrams.LazyModule[@js.Promise[Int32]] = @diagrams.LazyModule::new(() => {
      let _ = js_defer_int(0).wait()
      js_defer_int(55)
    },
  )
  let first = mod.get()
  assert_eq(first.wait(), 55)
  let cached = mod.get()
  assert_eq(cached.wait(), 55)
}

///|
async test "LazyModule::new retries cleanly right after sole waiter cancellation" {
  let attempts = Ref(0)
  let mod = @diagrams.LazyModule::new(() => {
    attempts.val += 1
    if attempts.val == 1 {
      @async.sleep(200)
      return 1
    }
    js_defer_int(88).wait()
  })
  let timed_out = @async.with_timeout_opt(10, () => mod.get())
  assert_eq(timed_out, None)
  // Immediate retry before the cancelled attempt finishes unwinding must not
  // join the cancelling task or abort.
  assert_eq(mod.get(), 88)
  assert_eq(mod.try_get(), Some(88))
  assert_eq(attempts.val, 2)
}
