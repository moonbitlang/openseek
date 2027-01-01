///|
async fn settle_result(
  status : @protocol.RunStatus?,
  request_id~ : String = "s",
  usage? : @protocol.Usage,
  usage_coverage? : Json,
  code~ : Int32 = 0,
  validate~ : (Json) -> Result[Json, String] = report => Ok(report),
) -> (Child, Json?) {
  let child : Child = {
    kind: "explore",
    label: "scout",
    session: "s",
    launch: Direct,
    outcome: None,
    usage: None,
    report: None,
    delivery_failed: false,
    workspace: InPlace,
  }
  let mut report = None
  @async.with_task_group(group => {
    let root = @fs.tmpdir(prefix="openseek-subagent-result-")
    defer @fs.remove(root, recursive=true)
    let scope : @agent_runtime.AgentTaskScope = AgentTaskScope(group)
    let launcher = Launcher(
      scope,
      runtime=BgJobRuntime(scope),
      children=ChildSession(root~, parent="p"),
      program="",
      args=[],
      result_dir=root,
    )
    let result_file = "\{root}/result.json"
    if status is Some(status) {
      let result : @protocol.RunResult = {
        request_id: Some(request_id),
        kind: None,
        status,
        session: None,
        usage,
        steps: usage_coverage.map(_ => 1),
      }
      let json = result.to_json()
      if json is Object(fields) && usage_coverage is Some(coverage) {
        fields["usage_coverage"] = coverage
      }
      @fs.write_text(result_file, json.stringify())
    }
    launcher.settle(child, Exited(code), result_file~, validate~)
    report = launcher.report(child.session)
  })
  (child, report)
}

///|
let result_usage : @protocol.Usage = {
  prompt_tokens: 1,
  completion_tokens: 2,
  total_tokens: 3,
  prompt_cache_hit_tokens: 0,
  prompt_cache_miss_tokens: 1,
}

///|
async test "partial and absent token reports are not complete or unstarted runs" {
  let status : @protocol.RunStatus = Completed(output={ "answer": "ok" })
  let (partial, _) = settle_result(Some(status), usage=result_usage, usage_coverage={
    "attempts": 2,
    "reported": 1,
  })
  assert_true(partial.usage is Some(Known(unaccounted=Some(_), ..)))
  let (unsplit, _) = settle_result(Some(status), usage={
    ..result_usage,
    prompt_tokens: 0,
    completion_tokens: 0,
    prompt_cache_miss_tokens: 0,
  })
  assert_true(unsplit.usage is Some(Known(unaccounted=Some(_), ..)))
  let (missing, _) = settle_result(Some(status), usage_coverage={
    "attempts": 1,
    "reported": 0,
  })
  assert_true(
    missing.usage
    is Some(Unavailable("the child recorded no token usage reports")),
  )
}

///|
async test "a report its kind rejects is Failed and is not kept" {
  let (child, report) = settle_result(Some(Completed(output={ "answer": 7 })), validate=_ => {
    Err("answer must be a string")
  })
  assert_true(
    child.outcome is Some(Failed("report rejected: answer must be a string")),
  )
  assert_true(child.report is None && report is None)
}

///|
async test "a result for another request is not this child's report" {
  let (child, report) = settle_result(
    Some(Completed(output={ "answer": "foreign" })),
    request_id="other",
    usage=result_usage,
  )
  assert_true(
    child.outcome is Some(Failed(reason)) && reason.contains("another request"),
  )
  assert_true(child.usage is Some(Unavailable(_)) && report is None)
}

///|
async test "a child that leaves no result is Failed by its exit code" {
  let (child, _) = settle_result(None, code=1)
  assert_true(
    child.outcome is Some(Failed("exited with code 1 without a result")),
  )
  assert_true(child.usage is Some(Unavailable("the child left no result")))
}

///|
async test "a result's own ending is the outcome" {
  for
    (status, expected) in [
      (@protocol.RunStatus::NoReport, @protocol.SubagentOutcome::NoReport),
      (MaxStepsExhausted, MaxSteps),
      (ContextYield(reason="full"), ContextYield),
      (Failed(reason="no key"), Failed("no key")),
    ] {
    let (child, _) = settle_result(Some(status), usage=result_usage)
    assert_eq(child.outcome, Some(expected))
    assert_true(
      child.usage
      is Some(Known(steps=None, prompt_tokens=1, completion_tokens=2, ..)),
    )
  }
}
