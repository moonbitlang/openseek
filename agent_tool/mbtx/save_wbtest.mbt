///|
async test "saved script reads wait for a shared edit and rollback to settle" {
  @vfs.with_tmpdir(ws => {
    @async.with_timeout(3000, () => {
      @async.with_task_group(group => {
        let state = @agent_tool.FileStateMap()
        let path = "\{ws}/saved.mbtx"
        let entered : @async.Queue[Unit] = Queue(kind=Unbounded)
        let release : @async.Queue[Unit] = Queue(kind=Unbounded)
        let edit = group.spawn(() => {
          state.with_access(() => {
            @fs.write_text(path, "transient source")
            entered.put(())
            release.get()
            @fs.write_text(path, "settled source")
          })
        })
        entered.get()
        let read = group.spawn(() => read_script_snapshot(state, path))
        assert_true(@async.with_timeout_opt(50, () => read.wait()) is None)
        release.put(())
        edit.wait()
        assert_eq(read.wait(), "settled source")
      })
    })
  })
}

///|
async test "save_script blocks writes into denied_writes roots directly and via symlink .." {
  @vfs.with_tmpdir(ws => {
    let artifacts = "\{ws}/.openseek/sessions/s1/artifacts"
    let scratch = "\{ws}/.openseek/sessions/s1/scratch"
    @fs.mkdir(scratch, recursive=true)
    let link = "\{ws}/scratch-link"
    @fs.symlink(target=scratch, link)
    let denied = @write_scope.DeniedWriteRoots(
      [artifacts],
      reason="artifacts directory is managed by the artifact tool",
    )
    for
      candidate in [
        ".openseek/sessions/s1/artifacts/pwn.mbtx",
        "\{ws}/scratch-link/../artifacts/pwn.mbtx",
        "\{ws}/.openseek/sessions/s1/artifacts/poison/../../escape.mbtx",
        "\{ws}/.openseek/sessions/s1/artifacts/poison\u{0}/../../escape.mbtx",
      ] {
      try
        ignore(
          save_script(
            ws,
            candidate,
            "fn main { println(1) }\n",
            read_only=false,
            denied_writes=denied,
            scratch_dir=scratch,
          ),
        )
      catch {
        err => assert_true("\{err}".contains("save blocked"), msg="\{err}")
      } noraise {
        _ => fail("expected save_script to block \{candidate}")
      }
    }
    assert_false(@fs.exists(artifacts))
  })
}
