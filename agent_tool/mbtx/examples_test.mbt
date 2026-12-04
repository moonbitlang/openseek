///|
/// These tests run the PTC example scripts through the real sandbox and host.
/// `dispatch` comes from mbtx_test.mbt.
async fn example_source(path : String) -> String {
  @fs.read_text(@fs.realpath(path))
}

///|
async test "ptc_guarded_edit example applies a clean fix and reports a reverted one" {
  @vfs.with_tmpdir(ws => {
    @async.with_task_group(group => {
      let lib =
        #|///|
        #|#deprecated("use `len` instead")
        #|pub fn length(xs : Array[Int]) -> Int {
        #|  xs.length()
        #|}
        #|
        #|///|
        #|pub fn len(xs : Array[Int]) -> Int {
        #|  xs.length()
        #|}
        #|
        #|///|
        #|pub fn total() -> Int {
        #|  length([1, 2, 3]) + length([4])
        #|}
        #|
      @vfs.FileSystem::from_pairs([
        ("moon.mod", "name = \"tmp/example\"\n"),
        ("lib/moon.pkg", ""),
        ("lib/lib.mbt", lib),
      ]).write_to(ws)
      let state = @agent_tool.FileStateMap()
      let service = @ptc.Service::start(
        group,
        Tools([
          state.serialize(@edit.definition(workspace_root=ws, file_state=state)),
        ]),
      )
      let tool = @mbtx.definition(
        workspace_root=ws,
        policy=test_main_policy,
        file_state=state,
        program_service=service,
        foreground_timeout_ms=120000,
      )
      let source = example_source("prompt/examples/ptc_guarded_edit.mbtx")
      let path = "\{ws}/lib/lib.mbt"
      let applied = @async.with_timeout(180000, () => {
        dispatch(tool, {
          "description": "guarded edit example",
          "ptc": true,
          "source": source,
          "cwd": ws,
          "args": [path, "length([1, 2, 3])", "len([1, 2, 3])", "14"],
        })
      })
      assert_false(applied.is_error, msg=applied.content)
      assert_true(
        applied.content.contains("applied; 1 warning(s) remain"),
        msg=applied.content,
      )
      assert_true(@fs.read_text(path).contains("len([1, 2, 3]) + length([4])"))
      // A fix that leaves an unused binding behind is reverted by the host,
      // and the script reports the counts it was given.
      let reverted = @async.with_timeout(180000, () => {
        dispatch(tool, {
          "description": "guarded edit example",
          "ptc": true,
          "source": source,
          "cwd": ws,
          "args": [
            path, "  len([1, 2, 3]) + length([4])", "  let unused = 0\n  len([1, 2, 3]) + len([4])",
            "14",
          ],
        })
      })
      assert_false(reverted.is_error, msg=reverted.content)
      assert_true(
        reverted.content.contains(
          "reverted: the warning count changed by 0 (>= revert_if_warning_delta_greater_or_equal=0)",
        ),
        msg=reverted.content,
      )
      assert_true(@fs.read_text(path).contains("len([1, 2, 3]) + length([4])"))
    })
  })
}
