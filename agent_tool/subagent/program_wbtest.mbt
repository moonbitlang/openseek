///|
async test "a recorded outcome stays running until its terminal record is published" {
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      let runtime_under_test : Ref[@bgjobs.BgJobRuntime?] = Ref(None)
      let mut at_terminal_event = None
      let runtime = @bgjobs.BgJobRuntime(AgentTaskScope(group), on_job_event=(
        kind,
        record,
      ) => {
        if kind is Finished &&
          record.subagent is Some(_) &&
          runtime_under_test.val is Some(runtime) {
          at_terminal_event = Some(job_state(runtime, record.id))
        }
      })
      runtime_under_test.val = Some(runtime)
      let capturing : @async.Queue[Unit] = Queue(kind=Unbounded)
      let release : @async.Queue[Unit] = Queue(kind=Unbounded)
      let other = runtime.start(
        program="node",
        args=["-e", "0"],
        command="other",
      )
      runtime.wait_any([other])
      defer @async.protect_from_cancel(() => release.put(()))
      let id = runtime.start(
        program="node",
        args=["-e", "0"],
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
      assert_true(job_state(runtime, id) is { "state": "running", .. })
      runtime.wait_any([id, other])
      assert_true(job_state(runtime, id) is { "state": "running", .. })
      release.put(())
      runtime.wait_any([id])
      assert_true(at_terminal_event is Some({ "state": "running", .. }))
      assert_true(
        job_state(runtime, id)
        is { "state": "ended", "outcome": "reported", .. },
      )
    })
  })
}
