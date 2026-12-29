///|
fn main {
  let executable = @executable.current_exe()
  let suffix = if executable.has_suffix(".exe") { ".exe" } else { "" }
  let engine = @env.get_env_var("OPENSEEK_ENGINE").unwrap_or(
    @pathx.Path(executable)
    .dirname()
    .join(Relative("openseek" + suffix))
    .to_string(),
  )
  let runtime_dir = @host.prepared_runtime_dir(executable)
  let host_mcp = @mcp.Server([], version="ssh-1")
  let resources = @host.HostResources::ssh(executable)
  let state = @api.ApiState(engine~, runtime_dir?, host_mcp~, resources~)
  @remote.serve_app_server(state, @stdio.stdin, @stdio.stdout)
}
