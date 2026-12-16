///|
/// Parse the whole `openseek` command tree and dispatch on the chosen subcommand.
/// The command tree requires a subcommand, so the parser rejects a bare
/// `openseek` (headless automation has no default action). argparse reads the
/// process arguments itself (dropping the program name); only the environment
/// has to be handed over, because `parse` defaults it to an empty map and the
/// `[env: OPENSEEK_*]` fallbacks would otherwise silently never fire.
pub async fn dispatch() -> Unit {
  let matches = @argparse.parse(
    @options.root_command(),
    env=@env.get_env_vars(),
  )
  // argparse rejects unknown and missing subcommands during parse, so the
  // absent case is unreachable.
  guard matches.subcommand is Some((name, m)) else {
    fail("missing subcommand (argparse should have rejected this)")
  }
  // Only the agent-running commands spawn children, and only they read the
  // setting at all: a malformed value must not break `sessions list`, for the
  // same reason `--api-key` is not argparse-`required`.
  if name is ("run" | "serve") {
    @options.export_retry_overrides(m)
  }
  match name {
    "setup" => @installation.setup()
    "run" => @run.run_task_command(m)
    "serve" => @serve.run_serve_command(m)
    "mcp" => @commands.run_mcp_command(m)
    "auth" => @commands.run_auth_command(m)
    "schedules" => {
      let request = @json.parse(
        @stdio.stdin.text.read_all(),
        reject_duplicate_keys=true,
      )
      let reply = @schedules.apply(request)
      @stdio.stdout.text.write(reply.stringify() + "\n")
    }
    "sessions" => @commands.run_sessions_command(m)
    name => fail("unhandled subcommand: \{name}")
  }
}
