///|
/// Blackbox tests share a process, including the environment used by provider
/// selection. Keep the settings directory and ambient keys isolated per test.
let settings_env_lock : @async.Mutex = Mutex()

///|
async fn with_test_settings(
  body : async (@engine.EngineManager) -> Unit,
  account_session? : () -> @engine.ProxyAccount?,
) -> Unit {
  settings_env_lock.acquire()
  defer settings_env_lock.release()
  let previous = ["DEEPSEEK", "GLM", "OPENSEEK_MODEL"].map(name => {
    let value = @sys.get_env_var(name)
    @sys.unset_env_var(name)
    (name, value)
  })
  defer (for (name, value) in previous {
    match value {
      Some(value) => @sys.set_env_var(name, value)
      None => @sys.unset_env_var(name)
    }
  })
  let dir = @fs.tmpdir(prefix="openseek-settings-")
  defer @fs.remove(dir, recursive=true)
  let actor = @engine.new_engine_actor(
    "unused",
    runtime_dir=Path(dir),
    workspaces=Registry(home=Path(dir)),
    account_session?,
  )
  body(actor.manager())
}
