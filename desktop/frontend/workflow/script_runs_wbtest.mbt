///|
test "inline and background traces keep distinct runs and merge with live children" {
  let start : (String) -> Json = child => {
    "name": "subagent",
    "arguments": { "kind": "explore", "label": child },
    "result": { "data": { "session": child } },
  }
  let child = "chat-sr-1"
  let info : @wire.SubagentInfo = {
    kind: "explore",
    label: "Map architecture",
    session: child,
    launch: Script(program="program-1", call=0),
    outcome: Some(Captured),
    usage: Some(
      Known(
        steps=Some(2),
        prompt_tokens=30,
        completion_tokens=10,
        cost_usd=None,
        source=Result,
        unaccounted=None,
      ),
    ),
    report: None,
    workspace: InPlace,
  }
  let trace : Json = { "ptc_job_id": "bg", "ptc_calls": [start(child)] }
  let call = (name : String, id : String, trace : Json) => @transcript.ToolCall::{
    call_id: id,
    name,
    arguments: None,
    children: [],
    trace: Some(trace),
    outcome: Done(content=Content([]), brief=None, is_error=false),
  }
  let calls = [
    call("mbtx", "call-a", trace),
    call("mbtx", "call-b", { "ptc_calls": [start("chat-sr-2")] }),
    call("job_output", "read", {
      "ptc_job_id": "bg",
      "ptc_calls": [
        start(child),
        {
          "name": "job_output",
          "result": { "data": { "subagent": info.to_json() } },
        },
      ],
    }),
  ]
  let items : Array[@transcript.TranscriptItem] = [
    {
      ts: None,
      sequence: None,
      kind: Assistant(
        reasoning=None,
        prose=None,
        calls~,
        replay=false,
        finished=true,
        end_sequence=None,
      ),
    },
  ]
  let job = (id : String, subagent : @wire.SubagentInfo?, data : Json?) => @protocol.JobView::{
    job: {
      generation: "one",
      id,
      revision: 1,
      command: "",
      description: None,
      cwd: None,
      state: Running,
      started_at_ms: 0,
      backgrounded_at_ms: 0,
      finished_at_ms: None,
      last_output_at_ms: None,
      output_file: None,
      output_persistent: false,
      output_bytes: 0,
      output_chars: 0,
      output_truncated: false,
      invalid_utf8: false,
      output_error: None,
      persistence_error: None,
      cleanup_error: None,
      subagent,
      data,
    },
    controllable: true,
    output_path: None,
    error: None,
  }
  let jobs = [
    job(
      "third",
      Some({ ..info, session: "chat-sr-3", outcome: None, usage: None, }),
      None,
    ),
    job("direct", Some({ ..info, session: "chat-sr-4", launch: Direct, }), None),
    job("first", Some(info), None),
    job("bg", None, Some(trace)),
  ]
  let runs = script_runs("chat", items, jobs)
  assert_eq(runs.length(), 2)
  let background = runs.iter().find_first(run => run.id == "bg").unwrap()
  assert_false(background.closed)
  assert_eq(background.rows.map(row => row.child), [child, "chat-sr-3"])
  assert_eq(background.rows[0].tokens, 40)
  assert_eq(background.rows[0].status, Some("captured"))
  assert_true(runs.iter().find_first(run => run.id == "call-b").unwrap().closed)
}
