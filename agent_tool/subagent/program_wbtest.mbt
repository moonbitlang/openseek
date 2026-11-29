///|
#cfg(not(platform="windows"))
async test "a recorded outcome stays running until its terminal record is published" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let runtime = @bgjobs.BgJobRuntime(AgentTaskScope(group))
      let capturing : @async.Queue[Unit] = Queue(kind=Unbounded)
      let release : @async.Queue[Unit] = Queue(kind=Unbounded)
      let other = runtime.start(
        program="/usr/bin/true",
        args=[],
        command="other",
      )
      runtime.wait_any([other])
      let id = runtime.start(
        program="/usr/bin/true",
        args=[],
        command="capture",
        subagent=() => {
          kind: "worker",
          label: "capture",
          session: "s",
          launch: Direct,
          outcome: Some(Captured),
          usage: None,
          report: None,
          workspace: InPlace,
        },
        on_end=_ => {
          capturing.put(())
          release.get()
        },
      )
      capturing.get()
      defer @async.protect_from_cancel(() => release.put(()))
      assert_true(job_state(runtime, id) is { "state": "running", .. })
      runtime.wait_any([id, other])
      assert_true(job_state(runtime, id) is { "state": "running", .. })
      release.put(())
      runtime.wait_any([id])
      assert_true(
        job_state(runtime, id)
        is { "state": "ended", "outcome": "reported", .. },
      )
    })
  })
}
