///|
/// What this engine holds of MCP: each configuration file and what came of
/// reading it, and each server of the merged configuration with what
/// connecting it came to once a script has reached it. Built once at startup
/// and kept for the engine's life, because the connections are — it is what an
/// `mcp_status` event reports.
struct McpRegistry {
  configs : Array[@protocol.McpConfigStatus]
  /// Each server of the merged configuration, in order.
  servers : Array[@mcptools.Server]
}

///|
/// Read every configuration file in `config_paths`, in order — a later file's
/// server replaces an earlier one of the same name. The servers each of
/// `skills` brings in its `mcp.json` join them, ahead of the files, so a
/// file's server replaces a skill's of the same name. A skill's configuration
/// expands the engine's environment plus `${OPENSEEK_SKILL_DIR}`, its own
/// directory. Stdio commands run as configured, without an
/// engine-injected sandbox. No server connects here: each connects in the
/// background on `scope`'s group
/// when a script first reaches it. `on_change` runs each time `status` may
/// have changed since — a server started connecting or settled, or a connected
/// server's connection closed — and must not block. Nothing here fails the
/// engine: a file that cannot be used and a server that cannot be reached are
/// recorded in the registry and reported as the events they always were.
pub async fn start_mcp(
  scope : @agent_runtime.AgentTaskScope,
  config_paths : Array[String],
  skills~ : Array[@agent_skill.Skill] = [],
  workspace_root~ : String,
  on_change? : () -> Unit,
) -> McpRegistry {
  let configs : Array[@protocol.McpConfigStatus] = []
  async fn load(
    path : String,
    env : Map[String, String],
    skill_dir : String?,
  ) -> Array[@mcpconfig.McpServer]? {
    let text = @fs.read_text(path) catch {
      error => {
        let error = "\{error}"
        @emit.emit(McpConfigUnreadable(path~, error~))
        configs.push({ path, state: Failed(error), })
        return None
      }
    }
    let decoded = @mcpconfig.decode(@json.parse(text), env~) catch {
      error => {
        let error = "\{error}"
        @emit.emit(McpConfigInvalid(path~, error~))
        configs.push({ path, state: Failed(error), })
        return None
      }
    }
    let servers = if skill_dir is Some(dir) {
      prepare_skill_servers(decoded, skill_dir=dir)
    } else {
      decoded
    }
    configs.push({ path, state: Loaded, })
    Some(servers)
  }

  let host_env = @env.get_env_vars()
  let skill_servers : Array[@mcpconfig.McpServer] = []
  for skill in skills {
    // Extract each skill's directory. Use the already-merged library so a
    // shadowed skill cannot contribute servers.
    guard skill.path().rev_split_once("/") is Some((dir, "SKILL.md")) else {
      continue
    }
    let dir = dir.to_owned()
    let path = "\{dir}/mcp.json"
    let has_config = @fs.exists(path) catch {
      error => {
        let error = "\{error}"
        @emit.emit(McpConfigUnreadable(path~, error~))
        configs.push({ path, state: Failed(error), })
        continue
      }
    }
    guard has_config else { continue }
    let skill_env = host_env.copy()
    skill_env[SkillDirEnv] = dir
    if load(path, skill_env, Some(dir)) is Some(servers) {
      skill_servers.append(servers)
    }
  }
  let loaded : Array[Array[@mcpconfig.McpServer]] = []
  for path in config_paths {
    if load(path, host_env, None) is Some(servers) {
      loaded.push(servers)
    }
  }
  let servers = @mcpconfig.merge([skill_servers, ..loaded]).map(server => {
    @mcptools.Server(
      scope.group(),
      server,
      client_name="openseek",
      client_version=@version.VERSION,
      workspace_root~,
      on_change?,
    )
  })
  { configs, servers, }
}

///|
/// The variable naming the directory of the skill whose `mcp.json` is being
/// read: its configuration may reference it as `${OPENSEEK_SKILL_DIR}`, and
/// its stdio servers find it in their environment.
const SkillDirEnv : String = "OPENSEEK_SKILL_DIR"

///|
/// Preserve stdio commands and arguments and provide the skill directory in
/// their environment. HTTP configurations, including headers helpers, pass through.
fn prepare_skill_servers(
  servers : Array[@mcpconfig.McpServer],
  skill_dir~ : String,
) -> Array[@mcpconfig.McpServer] {
  servers.map(server => {
    match server {
      Stdio(name~, command~, args~, env~) => {
        let program_env = env.copy()
        program_env[SkillDirEnv] = skill_dir
        Stdio(name~, command~, args~, env=program_env)
      }
      Http(..) => server
    }
  })
}

///|
/// Serve these servers to scripts through an MCP host on `scope`'s group,
/// which lives as long as the connections do; calls and listings wait, a
/// bounded time, for the servers they need (see `@mcphost.Service::start`).
/// Images in results are saved under `image_directory`, falling back to a
/// scope-owned temporary directory when MCP servers are configured without a
/// durable session directory. Without a configured server or `ask_user`
/// handler there is nothing to serve, and no host starts.
pub async fn McpRegistry::serve(
  self : McpRegistry,
  scope : @agent_runtime.AgentTaskScope,
  image_directory? : String,
  ask_user? : async (@protocol.AskUserPayload) -> String,
) -> @mcphost.Service? {
  guard ask_user is Some(_) || !self.servers.is_empty() else { return None }
  let image_directory = match image_directory {
    Some(dir) => Some(dir)
    None if !self.servers.is_empty() => {
      let dir = @fs.tmpdir(prefix="openseek-mcp-images-")
      scope
      .group()
      .add_defer(() => {
        @async.protect_from_cancel(() => {
          @fs.remove(dir, recursive=true) catch {
            _ => ()
          }
        })
      })
      Some(dir)
    }
    None => None
  }
  Some(
    @mcphost.Service::start(
      scope.group(),
      self.servers,
      image_directory?,
      ask_user?,
    ),
  )
}

///|
/// The registry as the `mcp_status` event reports it, with tools under the
/// servers' own names. A server's state is read now, not remembered: one that
/// connected and has since lost its connection is `Lost`, with the tools it
/// offered.
pub fn McpRegistry::status(self : McpRegistry) -> @protocol.McpStatus {
  let servers : Array[@protocol.McpServerStatus] = []
  for configured in self.servers {
    let server = configured.config()
    fn tools(entry : @mcptools.ServerEntry) -> Array[@protocol.McpTool] {
      entry.tools.map(tool => {
        name: tool.name,
        description: tool.description,
      })
    }

    let state : @protocol.McpServerState = match configured.try_wait() {
      None if !configured.started() => Idle
      None => Connecting
      Some({ connection: Live(client), .. } as entry) if client.is_closed() =>
        Lost(tools(entry))
      Some({ connection: Live(_), .. } as entry) => Connected(tools(entry))
      Some({ connection: NoTools, .. }) => NoTools
      Some({ connection: Failed(error), .. }) => Failed(error)
    }
    servers.push({
      name: server.name(),
      transport: match server {
        Stdio(..) => Stdio
        Http(..) => Http
      },
      target: server.target(),
      state,
    })
  }
  { configs: self.configs, servers, }
}
