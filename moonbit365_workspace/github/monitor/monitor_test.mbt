///|
test "a pending receipt never blocks another PR and generations survive reattachment" {
  let m = @monitor.Monitor()
  let a = "https://github.com/example/project/pull/1"
  let b = "https://github.com/example/project/pull/2"
  m.set_urls([a, b])
  let queries = m.due(100L)
  assert_eq(queries.length(), 2)
  let qa = queries.iter().find_first(q => q.url == a).unwrap()
  let qb = queries.iter().find_first(q => q.url == b).unwrap()
  let fail_a = m
    .record(qa, ChecksOpen(head="a", checks=ChecksFailed), 100L)
    .unwrap()
  let fail_b = m
    .record(qb, ChecksOpen(head="b", checks=ChecksFailed), 100L)
    .unwrap()
  assert_true(m.is_pending(fail_a.ticket))
  assert_true(m.settle(fail_b.ticket) is None)
  assert_true(m.is_pending(fail_a.ticket))
  assert_eq(m.delay(100L), Some(15000L))
  m.set_urls([b])
  m.set_urls([a, b])
  assert_false(m.is_pending(fail_a.ticket))
  assert_true(m.record(qa, ChecksClosed, 100L) is None)
  let replacement = m.due(100L)
  assert_eq(replacement.length(), 1)
  assert_eq(replacement[0].url, a)
  assert_true(m.settle(fail_a.ticket) is None)
}

///|
test "a retry or skipped round restarts green stabilization" {
  let m = @monitor.Monitor()
  m.set_urls(["https://github.com/example/project/pull/1"])
  let mut now = 0L
  let sample = snapshot => {
    let q = m.due(now)[0]
    let notice = m.record(q, snapshot, now)
    now += m.delay(now).unwrap()
    notice
  }
  let green : @github.PullRequestCheckSnapshot = ChecksOpen(
    head="a",
    checks=ChecksPassed(["ci"]),
  )
  assert_true(sample(green) is None)
  assert_true(sample(ChecksUnavailable("offline")) is None)
  assert_eq(now, 75000L)
  assert_true(sample(green) is None)
  let passed = sample(green).unwrap()
  assert_true(passed.outcome is Passed)
  assert_true(sample(ChecksOpen(head="a", checks=ChecksFailed)) is None)
  let failed = m.settle(passed.ticket).unwrap()
  assert_true(failed.outcome is Failed)
  assert_true(sample(green) is None)
  assert_true(sample(green) is None)
  assert_true(m.settle(failed.ticket) is None)
  assert_true(sample(green).unwrap().outcome is Passed)
}
