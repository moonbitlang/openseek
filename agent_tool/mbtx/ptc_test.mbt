///|
async test "PTC real script edits and receives reply without deadlock" {
  @vfs.with_tmpdir(ws => {
    @async.with_task_group(group => {
      @fs.write_text("\{ws}/note.txt", "old\n")
      let state = @agent_tool.FileStateMap()
      state.record_created(
        "\{ws}/note.txt",
        @agent_tool.content_digest("old\n"),
      )
      let definitions = [
        state.serialize(@edit.definition(workspace_root=ws, file_state=state)),
        state.serialize(
          @multi_edit.definition(workspace_root=ws, file_state=state),
        ),
      ]
      let service = @ptc.Service::start(group, Tools(definitions))
      let tool = @mbtx.definition(
        workspace_root=ws,
        policy=test_main_policy,
        file_state=state,
        program_service=service,
        foreground_timeout_ms=5000,
      )
      let output = @async.with_timeout(30000, () => {
        dispatch(tool, {
          "ptc": true,
          "source": (
            #|---
            #|import { "moonbitlang/openseek_tools@0.4.2" @tools, "moonbitlang/core/async" }
            #|---
            #|fn main {
            #|  let result = @tools.call("edit", { "path": "note.txt", "start_line": 1, "old_string": "old", "new_string": "new" })
            #|  if result.is_error { fail(result.content) }
            #|  let batch = @tools.call("multi_edit", { "edits": [
            #|    { "file": "note.txt", "start_line": 1, "old_string": "new", "new_string": "final" },
            #|  ] })
            #|  if batch.is_error { fail(batch.content) }
            #|  let rejected = @tools.call("multi_edit", { "edits": [
            #|    { "file": "note.txt", "start_line": 1, "old_string": "final", "new_string": "wrong" },
            #|    { "file": "note.txt", "start_line": 2, "old_string": "missing", "new_string": "wrong" },
            #|  ] })
            #|  if !rejected.is_error { fail("invalid batch accepted") }
            #|  println("reply received")
            #|}
          ),
        })
      })
      assert_false(output.is_error, msg=output.content)
      assert_true(output.content.contains("reply received"))
      assert_eq(@fs.read_text("\{ws}/note.txt"), "final\n")
      assert_true(
        state.created_and_unchanged(
          "\{ws}/note.txt",
          @agent_tool.content_digest("final\n"),
        ),
      )
      assert_true(
        output.data
        is Some(
          {
            "ptc_calls": [
              {
                "name": "edit",
                "status": "done",
                "result": { "is_error": false, .. },
                ..
              },
              ..,
            ],
            ..
          },
        ),
      )
    })
  })
}

///|
async test "PTC real script preserves imports and structured results" {
  @vfs.with_tmpdir(ws => {
    @async.with_task_group(group => {
      let probe = @agent_tool.AgentToolDefinition(
        name="web_search",
        description="offline search",
        schema=JsonSchema({}),
        program_callable=true,
        concurrent_safe=true,
        execute=Sync(_ => {
          @agent_tool.respond("sources", data={
            "sources": [{ "url": "https://example.com" }],
            "truncated": false,
          })
        }),
      )
      let service = @ptc.Service::start(group, Tools([probe]))
      let tool = @mbtx.definition(
        workspace_root=ws,
        policy=test_main_policy,
        program_service=service,
      )
      let output = dispatch(tool, {
        "ptc": true,
        "source": (
          #|---
          #|import { "moonbitlang/openseek_tools@0.4.2" @tools, "moonbitlang/core/async", "moonbitlang/core/async/fs" @files, }
          #|---
          #|fn main {
          #|  let result = @tools.call("web_search", { "query": "query" })
          #|  guard result.data is Some({ "sources": [{ "url": String(url), .. }], .. }) else { fail("missing data") }
          #|  println(url)
          #|  let denied = @tools.call("mbtx", {})
          #|  if !denied.is_error { fail("recursive mbtx was allowed") }
          #|}
        ),
      })
      assert_false(output.is_error, msg=output.content)
      assert_true(output.content.contains("https://example.com"))
    })
  })
}

///|
async test "PTC without a job runtime stays foreground and saves reusable original source" {
  @vfs.with_tmpdir(ws => {
    @async.with_task_group(group => {
      let service = @ptc.Service::start(group, Tools([]))
      let definition = @mbtx.definition(
        workspace_root=ws,
        policy=test_main_policy,
        job_dir=ws,
        auto_background_after_ms=1,
        foreground_timeout_ms=10000,
        program_service=service,
      )
      let source =
        #|---
        #|import { "moonbitlang/openseek_tools@0.4.2" @tools, "moonbitlang/core/async" @a, "moonbitlang/core/async/http" @h, "moonbitlang/core/json" @j, "moonbitlang/core/env" @e }
        #|---
        #|fn main {
        #|  @a.sleep(50)
        #|  let denied = @tools.call("mbtx", {})
        #|  if !denied.is_error { fail("recursive call allowed") }
        #|  println("foreground done")
        #|}
      for
        args in [
          ({ "ptc": true, "source": source, "filename": "saved.mbtx" } : Json),
          { "ptc": true, "filename": "saved.mbtx" },
        ] {
        let output = dispatch(definition, args)
        assert_false(output.is_error, msg=output.content)
        assert_true(output.content.contains("foreground done"))
      }
      assert_eq(@fs.read_text("\{ws}/saved.mbtx"), source)
      for
        args in [
          ({ "ptc": true, "source": source, "escalated": true } : Json),
          { "ptc": "yes", "source": source },
        ] {
        assert_true(dispatch(definition, args).is_error)
      }
    })
  })
}

///|
async test "PTC foreground timeout stops the active host call before returning" {
  @vfs.with_tmpdir(ws => {
    @async.with_task_group(group => {
      let started = Ref(false)
      let stopped = Ref(false)
      let tool = @agent_tool.AgentToolDefinition(
        name="block",
        description="block",
        schema=JsonSchema({}),
        program_callable=true,
        execute=Async(_ => {
          started.val = true
          defer {
            stopped.val = true
          }
          @async.sleep(60000)
          @agent_tool.respond("unexpected")
        }),
      )
      let service = @ptc.Service::start(group, Tools([tool]))
      let output = @async.with_timeout(30000, () => {
        dispatch(
          @mbtx.definition(
            workspace_root=ws,
            policy=test_main_policy,
            program_service=service,
            foreground_timeout_ms=1000,
          ),
          {
            "ptc": true,
            "source": "---\nimport { \"moonbitlang/openseek_tools@0.4.2\" @tools, \"moonbitlang/core/async\" }\n---\nfn main { @tools.call(\"block\", {}).content |> println }",
          },
        )
      })
      assert_true(output.is_error, msg=output.content)
      assert_true(started.val)
      assert_true(stopped.val)
      assert_true(
        output.data
        is Some({ "ptc_calls": [{ "status": "interrupted", .. }], .. }),
      )
    })
  })
}

///|
async test "PTC leaves the script namespace and source unchanged" {
  @vfs.with_tmpdir(ws => {
    @async.with_task_group(group => {
      let source =
        #|let tools = "user-owned name"
        #|fn main { println(tools) }
      let service = @ptc.Service::start(group, Tools([]))
      let output = dispatch(
        @mbtx.definition(
          workspace_root=ws,
          policy=test_main_policy,
          program_service=service,
        ),
        { "ptc": true, "source": source, "filename": "unchanged.mbtx" },
      )
      assert_false(output.is_error, msg=output.content)
      assert_true(output.content.contains("user-owned name"))
      assert_eq(@fs.read_text("\{ws}/unchanged.mbtx"), source)
      // No tool call was made, so no trace is persisted with the result.
      assert_true(output.data is None)
    })
  })
}

///|
/// A registry without a PTC service does not advertise `ptc`; an explicit
/// request for it is refused rather than silently run without tools.
async test "explicit PTC without a session service is an error" {
  @vfs.with_tmpdir(ws => {
    let output = dispatch(
      @mbtx.definition(workspace_root=ws, policy=test_main_policy),
      { "ptc": true, "source": "fn main { println(1) }" },
    )
    assert_true(output.is_error)
    assert_true(output.content.contains("unavailable"))
    // Omitted, null, or explicitly false: the plain path, no registration.
    for
      args in [
        ({ "source": "fn main { println(1) }" } : Json),
        { "ptc": null, "source": "fn main { println(1) }" },
        { "ptc": false, "source": "fn main { println(1) }" },
      ] {
      let output = dispatch(
        @mbtx.definition(workspace_root=ws, policy=test_main_policy),
        args,
      )
      assert_false(output.is_error, msg=output.content)
      assert_true(output.data is None)
    }
  })
}

///|
async test "PTC write and remove preserve existing permissions and deletion approval" {
  @vfs.with_tmpdir(ws => {
    @vfs.with_tmpdir(outside_root => {
      @vfs.FileSystem({
        "allowed/existing.txt": "old",
        "allowed/source.mbt": "fn f() -> Int { 1 }",
      }).write_to(ws)
      @async.with_task_group(group => {
        let scope = @write_scope.WriteScope::create(root=ws, allowed_paths=[
          "allowed",
        ])
        let state = @agent_tool.FileStateMap()
        let asked : Array[String] = []
        let tools = @agent_tool.Tools([
          state.serialize(
            @write.definition(
              workspace_root=ws,
              file_state=state,
              write_scope=scope,
            ),
          ),
          @remove.definition(
            workspace_root=ws,
            file_state=state,
            write_scope=scope,
            approval=ApprovalChannel(ask => {
              asked.push(ask.tool_name)
              @async.sleep(1100)
              state.with_access(() => ())
              AllowedOnce
            }),
          ),
        ])
        let service = @ptc.Service::start(group, tools, call_timeout_ms=1000)
        let tool = @mbtx.definition(
          workspace_root=ws,
          policy=test_main_policy,
          file_state=state,
          program_service=service,
        )
        let out = @async.with_timeout(30000, () => {
          dispatch(tool, {
            "source": (
              #|---
              #|import { "moonbitlang/openseek_tools@0.4.2" @tools, "moonbitlang/core/async", "moonbitlang/core/async/fs" }
              #|---
              #|fn main {
              #|  let made = @tools.call("write", { "path": "allowed/new.txt", "content": "created" })
              #|  if made.is_error { fail(made.content) }
              #|  for path in ["allowed/new.txt", "allowed/existing.txt"] {
              #|    let removed = @tools.call("remove", { "path": path, "reason": "cleanup" })
              #|    if removed.is_error { fail(removed.content) }
              #|  }
              #|  let outside = @tools.call("write", { "path": "outside.txt", "content": "blocked" })
              #|  if !outside.is_error { fail("scope restriction lifted") }
              #|  let source = @tools.call("write", { "path": "allowed/source.mbt", "content": "fn f() -> Int { 2 }" })
              #|  if !source.is_error { fail("source replacement permitted") }
              #|  let denied = try {
              #|    @fs.write_text("OUTSIDE_ROOT/forbidden.txt", "no", create_mode=CreateNew)
              #|    false
              #|  } catch { _ => true }
              #|  if !denied { fail("script policy lifted") }
              #|  println("PTC permissions preserved")
              #|}
            ).replace_all(old="OUTSIDE_ROOT", new=outside_root),
          })
        })
        assert_false(out.is_error, msg=out.content)
        assert_true(out.content.contains("PTC permissions preserved"))
        assert_eq(asked, ["remove"])
        assert_false(@fs.exists("\{ws}/allowed/new.txt"))
        assert_false(@fs.exists("\{ws}/allowed/existing.txt"))
        assert_false(@fs.exists("\{ws}/outside.txt"))
        assert_false(@fs.exists("\{outside_root}/forbidden.txt"))
        assert_eq(
          @fs.read_text("\{ws}/allowed/source.mbt"),
          "fn f() -> Int { 1 }",
        )
      })
    })
  })
}

///|
async test "PTC write and remove approve individual scope escapes without lifting the script policy" {
  @vfs.with_tmpdir(ws => {
    @vfs.with_tmpdir(outside_root => {
      @async.with_task_group(group => {
        let scope = @write_scope.WriteScope::create(root=ws, allowed_paths=[
          "allowed",
        ])
        let state = @agent_tool.FileStateMap()
        let asked : Array[String] = []
        let approval = @agent_runtime.ApprovalChannel(ask => {
          asked.push(ask.tool_name)
          // Human-paced waits are not the ordinary PTC execution deadline.
          @async.sleep(100)
          // Approval must not hold the file-operation gate.
          state.with_access(() => ())
          AllowedOnce
        })
        let tools = @agent_tool.Tools([
          @write.definition(
            workspace_root=ws,
            file_state=state,
            write_scope=scope,
            approval~,
          ),
          @remove.definition(
            workspace_root=ws,
            file_state=state,
            write_scope=scope,
            approval~,
          ),
        ])
        let service = @ptc.Service::start(group, tools, call_timeout_ms=20)
        let tool = @mbtx.definition(
          workspace_root=ws,
          policy=test_main_policy,
          file_state=state,
          program_service=service,
        )
        let out = @async.with_timeout(30000, () => {
          dispatch(tool, {
            "source": (
              #|---
              #|import { "moonbitlang/openseek_tools@0.4.2" @tools, "moonbitlang/core/async", "moonbitlang/core/async/fs" }
              #|---
              #|fn main {
              #|  let made = @tools.call("write", { "path": "outside.txt", "content": "created" })
              #|  if made.is_error { fail(made.content) }
              #|  let removed = @tools.call("remove", { "path": "outside.txt", "reason": "cleanup" })
              #|  if removed.is_error { fail(removed.content) }
              #|  let denied = try {
              #|    @fs.write_text("OUTSIDE_ROOT/forbidden.txt", "no", create_mode=CreateNew)
              #|    false
              #|  } catch { _ => true }
              #|  if !denied { fail("tool approval lifted the script policy") }
              #|  println("approved operations completed")
              #|}
            ).replace_all(old="OUTSIDE_ROOT", new=outside_root),
          })
        })
        assert_false(out.is_error, msg=out.content)
        assert_true(out.content.contains("approved operations completed"))
        assert_eq(asked, ["write", "remove"])
        assert_false(@fs.exists("\{ws}/outside.txt"))
        assert_false(@fs.exists("\{outside_root}/forbidden.txt"))
        assert_true(
          out.data
          is Some(
            {
              "ptc_calls": [
                { "name": "write", "status": "done", .. },
                { "name": "remove", "status": "done", .. },
              ],
              ..
            },
          ),
        )
      })
    })
  })
}
