///|
#cfg(not(platform="windows"))
async test "trajectory HTTP bridge serves incremental cursors, session logs, and job .out pages" {
  with_worktree_fork_fixture((manager, repo, store, _) => {
    let workspace = repo.resource_path()
    let target = manager.resolve_trajectory_target({
      session: "s-src",
      workspace,
      title: "Bridge source",
      archived: false,
      job_id: None,
      job_started_at_ms: None,
    })
    let first_traj = manager.trajectory_json(target)
    let first_json = @json.parse(first_traj)
    guard first_json
      is {
        "cursor": String(cursor),
        "root_session_id": "s-src",
        "spans": Array(initial_spans),
        ..
      } else {
      fail("expected trajectory JSON with cursor: \{first_traj}")
    }
    let unchanged_traj = manager.trajectory_json(target, cursor~)
    guard @json.parse(unchanged_traj)
      is { "unchanged": true, "cursor": String(unchanged_cursor), .. } else {
      fail("expected unchanged trajectory cursor echo: \{unchanged_traj}")
    }
    assert_eq(unchanged_cursor, cursor)
    let api_unchanged = manager.trajectory_api_reply(
      _ => Some(target),
      Some(target),
      "/api/trajectory/s-src?cursor=\{cursor}",
    )
    assert_eq(api_unchanged, Some((200, "OK", unchanged_traj)))
    assert_true(
      manager.trajectory_api_reply(
        _ => Some(target),
        Some(target),
        "/api/desktop/open_job?session=s-src&job=bg-1",
      )
      is None,
    )
    let sessions_text = manager.trajectory_sessions_json(target)
    guard @json.parse(sessions_text) is Array([root_row]) else {
      fail("expected single root session row: \{sessions_text}")
    }
    guard root_row
      is {
        "id": "s-src",
        "is_marker": false,
        "run_root": "s-src",
        "last_active": Number(_, ..),
        "first_prompt": String(_),
        ..
      } else {
      fail("unexpected /api/sessions schema: \{sessions_text}")
    }
    let env_text = manager.trajectory_session_envelope_json(target, "s-src")
    guard @json.parse(env_text)
      is { "found": true, "events_bytes": Number(bytes, ..), .. } else {
      fail("expected session envelope: \{env_text}")
    }
    let unchanged_env = manager.trajectory_session_envelope_json(
      target,
      "s-src",
      known_bytes=bytes.to_int64(),
    )
    assert_true(unchanged_env.contains("\"unchanged\":true"))
    // Path traversal or unrelated sessions outside the run must be rejected.
    assert_eq(
      manager.trajectory_session_envelope_json(target, "../other"),
      "{\"found\":false}",
    )
    // Write a job record + `.out` file under the session's jobs directory.
    let gen_dir = "\{store.root()}/sessions/s-src/jobs/gen-1"
    @fs.mkdir(gen_dir, permission=0o755, recursive=true)
    @fs.write_text("\{gen_dir}/bg-1.out", "line 1\nline 2\n")
    let record : @wire.JobRecord = {
      ..job_record_fixture(),
      state: Exited(0),
      started_at_ms: 1000L,
      finished_at_ms: Some(1500L),
      output_file: Some("bg-1.out"),
      output_bytes: 14L,
      output_chars: 14,
    }
    @fs.write_text("\{gen_dir}/bg-1.json", record.to_json().stringify())
    let job_page1 = manager.trajectory_job_reply_json(
      target,
      "s-src",
      "bg-1",
      cursor=0L,
      max_bytes=7,
    )
    guard @json.parse(job_page1)
      is {
        "found": true,
        "job": { "id": "bg-1", "generation": "gen-1", .. },
        "output": { "text": "line 1\n", "next_offset": 7.0, "size": 14.0, .. },
        ..
      } else {
      fail("expected job page 1 output: \{job_page1}")
    }
    let job_page2 = manager.trajectory_job_reply_json(
      target,
      "s-src",
      "bg-1",
      cursor=7L,
      max_bytes=64,
    )
    guard @json.parse(job_page2)
      is {
        "found": true,
        "output": { "text": "line 2\n", "next_offset": 14.0, "size": 14.0, .. },
        ..
      } else {
      fail("expected job page 2 output: \{job_page2}")
    }

    // Append a new user + terminal turn to `s-src` so incremental tail parser
    // picks up the tail without re-reading the prefix, adding a Turn span.
    let log_path = "\{store.root()}/sessions/s-src/openseek_session-s-src.jsonl"
    let before = @fs.read_text(log_path)
    let extra_events = "{\"sequence\":98,\"ts\":99990,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":[{\"type\":\"text\",\"text\":\"tail turn\"}]}}}\n{\"sequence\":99,\"ts\":99999,\"item\":{\"kind\":\"terminal\",\"payload\":{\"kind\":\"finished\",\"message\":\"tail done\"}}}\n"
    @fs.write_text(log_path, before + extra_events)
    let updated = manager.trajectory_json(target, cursor~)
    assert_true(updated != "{\"unchanged\":true}")
    guard @json.parse(updated)
      is { "spans": Array(updated_spans), "cursor": String(next_cursor), .. } else {
      fail("expected updated spans JSON")
    }
    assert_true(updated_spans.length() > initial_spans.length())

    // Rewrite/shrink back to `before` (changing size + tail anchor) so
    // `read_incremental` falls back safely to `Reset` and re-parses from 0.
    @fs.write_text(log_path, before)
    let reset_reply = manager.trajectory_json(target, cursor=next_cursor)
    assert_true(reset_reply != "{\"unchanged\":true}")
    guard @json.parse(reset_reply) is { "spans": Array(reset_spans), .. } else {
      fail("expected reset spans JSON")
    }
    assert_eq(reset_spans.length(), initial_spans.length())
    assert_true(manager.trajectory_turn_json(target, "missing-turn") is None)

    // Missing child log referenced in tool_result marks cursor `-partial`, avoids
    // poisoning `bridge_trajectory_cache`, and resolves cleanly once written.
    let before_child_ref = @fs.read_text(log_path)
    let parent_ref_line = "{\"sequence\":90,\"ts\":12000,\"item\":{\"kind\":\"assistant\",\"payload\":{\"content\":\"\",\"tool_calls\":[{\"id\":\"sub1\",\"name\":\"subagent\",\"arguments\":\"{\\\"role\\\":\\\"Audit\\\",\\\"prompt\\\":\\\"check\\\"}\"}]}}}\n{\"sequence\":91,\"ts\":12500,\"item\":{\"kind\":\"tool_result\",\"payload\":{\"tool_call_id\":\"sub1\",\"tool_name\":\"subagent\",\"content\":[{\"type\":\"text\",\"text\":\"ok\"}],\"data\":{\"session\":\"s-src-sr-1\"}}}}\n"
    @fs.write_text(log_path, before_child_ref + parent_ref_line)
    @fs.mkdir(
      "\{store.root()}/sessions/s-src-sr-1",
      permission=0o755,
      recursive=true,
    )
    // Child directory exists without its `.jsonl` log -> partial read.
    let partial_traj = manager.trajectory_json(target)
    guard @json.parse(partial_traj)
      is { "cursor": String(partial_cursor), "sessions": Array(p_sessions), .. } else {
      fail("expected partial trajectory JSON: \{partial_traj}")
    }
    assert_true(partial_cursor.has_suffix("-partial"))
    assert_eq(p_sessions.length(), 1)
    let child_log = "{\"sequence\":1,\"ts\":12100,\"item\":{\"kind\":\"user\",\"payload\":{\"content\":[{\"type\":\"text\",\"text\":\"sub work\"}]}}}\n{\"sequence\":2,\"ts\":12400,\"item\":{\"kind\":\"terminal\",\"payload\":{\"kind\":\"finished\",\"message\":\"done\"}}}\n"
    @fs.write_text(
      "\{store.root()}/sessions/s-src-sr-1/openseek_session-s-src-sr-1.jsonl",
      child_log,
    )
    let healed_traj = manager.trajectory_json(target, cursor=partial_cursor)
    assert_true(healed_traj != "{\"unchanged\":true}")
    guard @json.parse(healed_traj)
      is { "cursor": String(healed_cursor), "sessions": Array(h_sessions), .. } else {
      fail("expected healed trajectory JSON: \{healed_traj}")
    }
    assert_false(healed_cursor.has_suffix("-partial"))
    assert_eq(h_sessions.length(), 2)
  })
}
