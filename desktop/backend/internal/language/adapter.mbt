///|
pub using @workspace_ide {
  type MoonCliState,
  type DiagnosticsPush,
  type LanguageError,
  lsp_hover,
  lsp_open,
  moonide_definition,
  moonide_references,
  moonide_codelens,
  workspace_symbols,
  moon_package_graph,
}

///|
/// Standard-library authority comes from the selected executable's toolchain.
async fn toolchain_stdlib_root(
  toolchain : @moonbit.ResolvedToolchain,
) -> @pathx.Absolute? {
  @pathx.Path(@fs.realpath(toolchain.bin_dir.join("../lib/core").to_string())).to_absolute() catch {
    _ => None
  }
}

///|
async fn lookup_workspace(session : String, root : String) -> @pathx.Absolute? {
  match @work_dir.resolve_in_workspace(session, "", workspace=root) {
    Some(root) => Some(root)
    None => @work_dir.resolve_in_workspace(session, "")
  }
}

///|
async fn toolchain_config(
  engine : String,
  runtime_dir : @pathx.Path?,
  source : @moonbit.ToolchainSource,
) -> @workspace_ide.ToolSpawnConfig {
  let resolved = @moonbit.resolve_toolchain(engine, runtime_dir?, source~)
  {
    command: resolved.moon.to_string(),
    env: Some(resolved.tool_env()),
    stdlib_root: toolchain_stdlib_root(resolved),
  }
}

///|
pub fn new_state(
  engine : String,
  runtime_dir? : @pathx.Path,
  source~ : @moonbit.ToolchainSource,
) -> MoonCliState {
  @workspace_ide.MoonCliState(lookup=lookup_workspace, toolchain=() => {
    toolchain_config(engine, runtime_dir, source)
  })
}
