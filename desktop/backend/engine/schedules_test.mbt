///|
async test "editing a schedule keeps its deadline unless its timing changes" {
  let root : @pathx.Path = Path(@fs.tmpdir(prefix="schedules-edit-"))
  defer @fs.remove(root.to_string(), recursive=true)
  let manager = @engine.new_engine_actor("unused").manager()
  let service = @engine.Schedules(manager, Some(root))
  // Five minutes away on an hourly plan: no recomputed deadline lands there.
  let deadline = @async.now() + 5 * 60000
  let entry : @protocol.ScheduleEntry = {
    id: "hourly",
    spec: {
      name: "hourly",
      task: "inspect the project",
      workspace: None,
      model: None,
      timing: Every(60),
      timeout_minutes: 1,
    },
    state: Active(next_at=deadline),
    run_requested: false,
    skipped: None,
  }
  let state : @protocol.SchedulesReply = { entries: [entry], runs: [], }
  let store : Json = { "version": 2, "state": state.to_json() }
  @fsx.ensure_dir(root.join("schedules"))
  @fsx.write_text(root.join("schedules/schedules.json"), store.stringify())
  ignore(service.list())
  guard service.save({
      id: Some("hourly"),
      spec: { ..entry.spec, name: "renamed", task: "inspect again", },
      run_now: false,
    })
    is Changed(renamed) else {
    fail("the host refused the schedule change")
  }
  assert_eq(renamed.entries[0].state, Active(next_at=deadline))
  assert_eq(renamed.entries[0].spec.name, "renamed")
  guard service.save({
      id: Some("hourly"),
      spec: { ..entry.spec, timing: Every(30), },
      run_now: false,
    })
    is Changed(retimed) else {
    fail("the host refused the schedule change")
  }
  guard retimed.entries[0].state is Active(next_at~) else {
    fail("a retimed interval schedule has a deadline")
  }
  assert_true(next_at > deadline)
}
