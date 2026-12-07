///|
const WAIT_FOR_STDIN_EOF : String = "process.stdin.resume();"

///|
async test "wait_any ignores unrelated completions and validates all ids" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let jobs = BgJobRuntime(AgentTaskScope(group))
      let (input, release) = @process.write_to_process()
      defer input.close()
      defer release.close()
      let first = jobs.start(
        program="node",
        args=["-e", WAIT_FOR_STDIN_EOF],
        command="first",
        stdin=Shared(input),
      )
      let (other_input, other_release) = @process.write_to_process()
      defer other_input.close()
      defer other_release.close()
      let other = jobs.start(
        program="node",
        args=["-e", WAIT_FOR_STDIN_EOF],
        command="other",
        stdin=Shared(other_input),
      )
      let mut woke = false
      let waiter = group.spawn(() => {
        jobs.wait_any([first])
        woke = true
      })
      other_release.close()
      jobs.wait_any([other])
      @async.pause()
      assert_false(woke)
      // Even with a completed job, an invalid sibling must be rejected.
      try jobs.wait_any([other, "unknown"]) catch {
        _ => ()
      } noraise {
        _ => fail("unknown id was ignored")
      }
      release.close()
      waiter.wait()
      assert_true(woke)
      jobs.wait_any([first, other]) // Already completed: no new signal needed.
      assert_true(jobs.pending().is_empty())
    })
  })
}

///|
async test "pending covers terminal cleanup and notice publication" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let entered : @async.Queue[Unit] = Queue(kind=Unbounded)
      let release : @async.Queue[Unit] = Queue(kind=Unbounded)
      let mut notices = 0
      let jobs = BgJobRuntime(AgentTaskScope(group), on_job_exit=_ => {
        notices += 1
      })
      let exec = @shell_exec.ShellExecution::start(
        AgentTaskScope(group),
        program="node",
        args=["-e", "process.exit(0)"],
      )
      let id = jobs.adopt(exec, command="cleanup gate", on_terminal=() => {
        entered.put(())
        release.get()
      })
      entered.get()
      defer @async.protect_from_cancel(() => release.put(()))
      assert_true(jobs.snapshot(id) is Some(job) && job.status is Running)
      assert_true(jobs.records() is [record] && record.state is Stopping)
      assert_eq(jobs.pending().length(), 1)
      assert_false(jobs.is_published(id))
      assert_eq(notices, 0)
      release.put(())
      jobs.wait_any([id])
      assert_eq(notices, 1)
      assert_true(jobs.is_published(id))
      assert_true(jobs.pending().is_empty())
    })
  })
}

///|
async test "cancelled wait does not cancel a job or consume later completion" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let jobs = BgJobRuntime(AgentTaskScope(group))
      let (input, release) = @process.write_to_process()
      defer input.close()
      defer release.close()
      let id = jobs.start(
        program="node",
        args=["-e", WAIT_FOR_STDIN_EOF],
        command="alive",
        stdin=Shared(input),
      )
      let waiter = group.spawn(() => jobs.wait_any([id]), allow_failure=true)
      @async.pause()
      waiter.cancel()
      waiter.wait() catch {
        _ => ()
      }
      assert_true(jobs.snapshot(id) is Some(job) && job.status is Running)
      release.close()
      jobs.wait_any([id])
      assert_true(jobs.snapshot(id) is Some(job) && job.status is Exited(0))
    })
  })
}

///|
async test "terminal jobs freeze metadata and release the live supplier" {
  @async.with_task_group(group => {
    let live = Ref(1)
    let reads = Ref(0)
    let jobs = BgJobRuntime(AgentTaskScope(group))
    let exec = @shell_exec.ShellExecution::start(
      AgentTaskScope(group),
      program="node",
      args=["-e", "process.exit(0)"],
    )
    let id = jobs.adopt(exec, command="metadata snapshot", data=() => {
      reads.val += 1
      { "value": live.val }
    })
    jobs.wait_any([id])
    let final_reads = reads.val
    live.val = 2
    assert_true(
      jobs.snapshot(id) is Some({ data: Some({ "value": 1, .. }), .. }),
    )
    assert_true(jobs.records() is [{ data: Some({ "value": 1, .. }), .. }])
    assert_eq(reads.val, final_reads)
  })
}

///|
/// A live job's metadata publication that cannot be persisted must reach the
/// caller: the PTC program retains it as a trace error and fails the job.
async test "metadata_changed reports a publication that could not be persisted" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let dir = @fs.tmpdir(prefix="bgjobs-metadata-")
      defer @async.protect_from_cancel(() => {
        @fs.remove(dir, recursive=true) catch {
          _ => ()
        }
      })
      let jobs = BgJobRuntime(
        AgentTaskScope(group),
        spill_dir=dir,
        persistent_logs=true,
      )
      let (input, release) = @process.write_to_process()
      defer input.close()
      defer release.close()
      let id = jobs.start(
        program="node",
        args=["-e", WAIT_FOR_STDIN_EOF],
        command="metadata",
        stdin=Shared(input),
      )
      jobs.metadata_changed(id)
      // Put a directory where the record file goes: the atomic rename fails.
      let record = "\{dir}/\{@protocol.job_storage_name(id)}.json"
      @fs.remove(record)
      @fs.mkdir(record)
      let reported = try {
        jobs.metadata_changed(id)
        false
      } catch {
        _ => true
      }
      assert_true(reported)
      release.close()
      jobs.wait_any([id])
    })
  })
}

///|
async test "stalled persistence reports failure without blocking the next publication" {
  @async.with_timeout(1000, () => {
    @async.with_task_group(group => {
      let errors : Array[String] = []
      let jobs = BgJobRuntime(AgentTaskScope(group), on_job_event=(_, record) => {
        if record.persistence_error is Some(error) {
          errors.push(error)
        }
      })
      let (input, release) = @process.write_to_process()
      defer input.close()
      defer release.close()
      let id = jobs.start(
        program="node",
        args=["-e", WAIT_FOR_STDIN_EOF],
        command="persistence test",
        stdin=Shared(input),
      )
      let entered : @async.Queue[Unit] = Queue(kind=Unbounded)
      let blocked : @async.Queue[Unit] = Queue(kind=Unbounded)
      let first = group.spawn(() => {
        jobs.publish_record(id, Updated, Some(20), _ => {
          entered.put(())
          blocked.get()
        })
      })
      entered.get()
      let next = group.spawn(() => jobs.metadata_changed(id))
      first.wait()
      next.wait()
      assert_true(errors is [error] && error.contains("Timeout"))
      release.close()
      jobs.wait_any([id])
      assert_true(jobs.snapshot(id) is Some({ status: Exited(0), .. }))
    })
  })
}

///|
/// Only the frequent Started/Updated writes are bounded. The terminal record
/// is written once and read back after a restart, so a slow disk delays it
/// rather than losing it.
async test "terminal publication waits out a slow persistence write" {
  assert_eq(persistence_deadline_ms(Started), Some(5000))
  assert_eq(persistence_deadline_ms(Updated), Some(5000))
  assert_eq(persistence_deadline_ms(Finished), None)
  assert_eq(persistence_deadline_ms(Failed), None)
  @async.with_timeout(1000, () => {
    @async.with_task_group(group => {
      let events : Array[(@protocol.JobEventKind, String?)] = []
      let jobs = BgJobRuntime(AgentTaskScope(group), on_job_event=(kind, record) => {
        events.push((kind, record.persistence_error))
      })
      let id = jobs.start(
        program="node",
        args=["-e", "process.exit(0)"],
        command="terminal",
      )
      jobs.wait_any([id])
      let written : Array[Unit] = []
      let entered : @async.Queue[Unit] = Queue(kind=Unbounded)
      let blocked : @async.Queue[Unit] = Queue(kind=Unbounded)
      let terminal = group.spawn(() => {
        jobs.publish_record(id, Finished, persistence_deadline_ms(Finished), _ => {
          entered.put(())
          blocked.get()
          written.push(())
        })
      })
      entered.get()
      // Longer than the bounded Updated deadline used above; the terminal
      // write is still waiting, not abandoned.
      @async.sleep(60)
      blocked.put(())
      terminal.wait()
      assert_eq(written.length(), 1)
      assert_true(events.last() is Some((Finished, None)))
    })
  })
}
