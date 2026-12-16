///|
/// Archive, deletion and edit operations require a connected actor. Wait for
/// its public signal and shut it down with the group. No run is submitted.
async fn with_running_engine(
  workspaces : @workspaces.Registry,
  body : async (@engine.EngineManager) -> Unit,
) -> Unit {
  let actor = @engine.new_engine_actor("unused", workspaces~)
  @async.with_task_group(group => {
    let ready : @async.Queue[Unit] = Queue(kind=Blocking(1))
    group.spawn_bg(no_wait=true, () => {
      actor.run(
        EventSink(event => {
          if event is Connected(_) {
            ignore(ready.try_put(()) catch { _ => false })
          }
        }),
        _ => (),
      )
    })
    @async.with_timeout(3000, () => ready.get())
    body(actor.manager())
  })
}

///|
/// Use physical paths to match the workspace registry on symlinked temp
/// directories such as /tmp on macOS.
#cfg(not(platform="windows"))
async fn worktree_test_root(prefix : String) -> @pathx.Absolute {
  @pathx.Path(@fs.realpath(@fs.tmpdir(prefix~))).resolve()
}

///|
async fn prepare_git_repo(dir : @pathx.Absolute) -> Unit {
  @fsx.ensure_dir(dir.to_path())
  ignore(@gitx.run(dir, ["init", "-q"]))
  ignore(
    @gitx.run(dir, [
      "-c", "user.email=test@example.com", "-c", "user.name=test", "-c", "commit.gpgsign=false",
      "commit", "--allow-empty", "-q", "-m", "init",
    ]),
  )
}

///|
/// Resolve the registered directory the same way a desktop client opening
/// this path does. The caller chooses whether the workspace needs a repo.
async fn attach_test_workspace(
  workspaces : @workspaces.Registry,
  dir : @pathx.Absolute,
  git~ : Bool,
) -> @pathx.Absolute {
  if git {
    prepare_git_repo(dir)
  } else {
    @fsx.ensure_dir(dir.to_path())
  }
  ignore(workspaces.add(dir.to_string(), _ => ()))
  guard @work_dir.attached_workspace_dir(dir, workspaces~) is Some(registered) else {
    fail("workspace was not registered: \{dir}")
  }
  registered
}
