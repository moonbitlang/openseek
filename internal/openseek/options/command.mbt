///|
fn dir_option() -> @argparse.OptionArg {
  OptionArg(
    "dir",
    long="dir",
    default_values=["."],
    about="Workspace directory for relative paths; creates only the final path component if its parent exists.",
  )
}

///|
/// Session artifacts directory override for `run` and `serve`. Deliberately
/// has no environment variable binding so a child run cannot inherit its
/// parent's artifacts root.
fn artifacts_dir_option() -> @argparse.OptionArg {
  OptionArg(
    "artifacts-dir",
    long="artifacts-dir",
    default_values=[""],
    about="Directory for durable session artifacts; defaults to <session-dir>/artifacts for durable sessions.",
  )
}

///|
/// Disable the built-in `artifact` tool and session artifact store for `run`
/// and `serve`.
fn no_artifacts_flag() -> @argparse.FlagArg {
  FlagArg(
    "no-artifacts",
    long="no-artifacts",
    about="Disable durable session artifacts and do not register the built-in artifact tool.",
  )
}

///|
/// Engine-only options for the agent-running subcommands (`run`, `serve`,
/// `mcp`). The agent-shared options (`--api-key`, `--model`, `--api-url`,
/// `--max-steps`, `--thinking`, `--session`, `--session-root`) are root globals
/// (see `root_command`) inherited here — redeclaring a global is a build error.
fn agent_options() -> Array[@argparse.OptionArg] {
  [dir_option(), ..prompt_options()]
}

///|
/// What a system prompt is assembled from besides `--dir` and `--model`:
/// shared by the commands that run an agent and by `sessions fork`, which
/// writes the prompt of the session it creates.
fn prompt_options() -> Array[@argparse.OptionArg] {
  [
    OptionArg(
      "system-prompt-file",
      long="system-prompt-file",
      env="OPENSEEK_SYSTEM_PROMPT_FILE",
      default_values=[""],
      about="Read the complete system prompt from this file instead of the built-in prompt.",
    ),
    OptionArg(
      "system-prompt-addendum-file",
      long="system-prompt-addendum-file",
      env="OPENSEEK_SYSTEM_PROMPT_ADDENDUM_FILE",
      default_values=[""],
      about="Append this file to the selected system prompt for prompt experiments.",
    ),
    OptionArg(
      "global-skills-dir",
      long="global-skills-dir",
      env="OPENSEEK_GLOBAL_SKILLS_DIR",
      default_values=[""],
      about="User-level skills directory advertised alongside workspace skills; empty means $HOME/.openseek/skills, or %USERPROFILE%/.openseek/skills on Windows.",
    ),
    OptionArg(
      "skills-dir",
      long="skills-dir",
      action=Append,
      default_values=[""],
      about="Another skills directory, advertised alongside the user-level and workspace ones, which shadow its same-named skills. Repeat to add more; empty values are ignored.",
    ),
    OptionArg(
      "mcp-config",
      long="mcp-config",
      action=Append,
      env="OPENSEEK_MCP_CONFIG",
      default_values=[""],
      about="Path to a JSON file of MCP servers ({\"mcpServers\": {\"<name>\": {\"command\", \"args\", \"env\"} | {\"url\", \"headers\"}}}); each server's tools (stdio subprocess or Streamable HTTP) are offered to the agent's scripts through the tools SDK's mcp package. A skill directory may bring servers of its own in an mcp.json beside its SKILL.md. Each server connects when a script first reaches it. Repeat to merge files in order; later servers with the same name replace earlier ones. Empty values are ignored; an empty value alone loads no file, even with OPENSEEK_MCP_CONFIG set.",
    ),
  ]
}

///|
/// The whole `openseek` command tree: the headless engine under
/// `run`/`serve`/`mcp`/`sessions`. The shared agent options
/// (`--api-key`, `--model`, …) sit on the root as globals, so every engine
/// subcommand inherits them in any position (`openseek --api-key k run`,
/// `openseek run --api-key k`). `subcommand_required=true` makes a bare
/// `openseek` an error — automation has no default action; the interactive UI is
/// the separate `openseek_tui` binary. `disable_help_subcommand` keeps a `help`
/// word from shadowing the parse. Parsed once in `dispatch`.
pub fn root_command() -> @argparse.Command {
  Command(
    "openseek",
    about="DeepSeek-backed MoonBit coding agent (headless automation CLI).",
    version="openseek \{@version.VERSION}",
    options=@cli.agent_shared_options(global=true),
    subcommands=[
      Command(
        "setup",
        about="Install bundled rg and missing dependencies in ~/.moon and ~/.openseek.",
      ),
      Command(
        "run",
        about="Run one task headlessly; print its answer on stdout and its progress on stderr.",
        options=[
          ..agent_options(),
          artifacts_dir_option(),
          review_deadline_option(),
          // Only `run` and `serve` build an approval channel. On the shared
          // bundle this also reached `mcp`, where it parses and then does
          // nothing — and where an exported OPENSEEK_APPROVAL would have bound
          // commands that cannot honour it.
          approval_option(),
          // No env binding: an exported path would be inherited by every
          // child `run`, and siblings would overwrite each other's result.
          OptionArg(
            "result-file",
            long="result-file",
            about="Write how the run ended (status, answer, session, token usage) to this file as JSON once it is over; see docs/protocols/run-result.md. A missing file means the run did not finish.",
          ),
          OptionArg(
            "result-root",
            long="result-root",
            about="The directory --result-file must be written in: the result must be a new file inside it. A launcher pins it to decide where a run it starts may write.",
          ),
          OptionArg(
            "kind",
            long="kind",
            about="Run a preset instead of the general agent: explore, review, approval, worker, pattern-repair, or echo (general selects the general agent). Needs --input-format json; the request's input is the preset's input.",
          ),
          // No env binding: a token is for exactly one launch.
          OptionArg(
            "claim",
            long="claim",
            about="Start the --kind run in the --session its launcher claimed for it, presenting the claim's token. Without it, a --kind run refuses a session that already exists.",
          ),
          OptionArg(
            "input-format",
            long="input-format",
            default_values=["text"],
            about="text: the task is the command-line words. json: read one JSON request from stdin instead (see docs/protocols/run-result.md).",
          ),
        ],
        flags=[
          FlagArg(
            "no-session",
            long="no-session",
            about="Run ephemerally: do not record this run to a durable session.",
          ),
          no_artifacts_flag(),
          FlagArg(
            "inspect",
            long="inspect",
            about="Watch this run live in the browser: start (or reuse) the session viewer, `moonx moonbitlang/inspect --ensure --watch`, print its link and open it in your default browser before the agent starts. Needs a recorded session.",
          ),
          review_gate_flag(),
          FlagArg(
            "cancel-on-stdin-eof",
            long="cancel-on-stdin-eof",
            about="For a parent that launches this run: read the JSON request as one line, keep reading stdin, and cancel the run when it closes. Needs --input-format json. The run delegates no further work.",
          ),
        ],
        positionals=[
          PositionArg(
            "task",
            num_args=ValueRange(lower=0),
            about="Task description.",
          ),
        ],
      ),
      Command(
        "serve",
        about="Session server: read JSONL commands (prompt/steer/cancel/compact/goal) from stdin.",
        options=[
          ..agent_options(),
          artifacts_dir_option(),
          review_deadline_option(),
          approval_option(),
          // No env binding: an exported name would hand every session this
          // shell serves to another agent.
          OptionArg(
            "agent",
            long="agent",
            about="Let another program's agent run this session over the Agent Client Protocol: agy (Antigravity) or codex (through codex-acp). It uses its own model, tools and sign-in. Needs --session, which only that agent can continue afterwards.",
          ),
        ],
        flags=[
          FlagArg(
            "no-session",
            long="no-session",
            about="Run ephemerally: do not record this server's conversation to a durable session.",
          ),
          no_artifacts_flag(),
          review_gate_flag(),
        ],
      ),
      Command(
        "mcp",
        about="List configured MCP servers and the tools they expose.",
        options=agent_options(),
      ),
      Command(
        "auth",
        about="Manage ChatGPT Plus/Pro OpenAI OAuth credentials and live models.",
        subcommand_required=true,
        disable_help_subcommand=true,
        subcommands=[
          Command(
            "login",
            about="Sign in with ChatGPT Plus/Pro OAuth (PKCE) and cache live models.",
            flags=[
              FlagArg(
                "manual",
                long="manual",
                about="Skip the local localhost:1455 callback listener and paste the redirect URL or code manually.",
              ),
            ],
            positionals=[
              PositionArg(
                "service",
                num_args=ValueRange(lower=0, upper=1),
                about="OAuth provider to sign in to (default: openai).",
              ),
            ],
          ),
          Command(
            "logout",
            about="Remove stored OpenAI OAuth credentials and cached models.",
            positionals=[
              PositionArg(
                "service",
                num_args=ValueRange(lower=0, upper=1),
                about="OAuth provider to sign out of (default: openai).",
              ),
            ],
          ),
          Command(
            "status",
            about="Show OpenAI OAuth sign-in status and cached model count.",
          ),
          Command(
            "models",
            about="Fetch and print the live OpenAI models available to the signed-in account.",
          ),
        ],
      ),
      Command(
        "sessions",
        about="Manage durable sessions.",
        subcommand_required=true,
        disable_help_subcommand=true,
        subcommands=[
          Command("list", about="List durable sessions (see --format).", options=[
            dir_option(),
            OptionArg(
              "format",
              long="format",
              default_values=["text"],
              about="Output format: text or json.",
            ),
          ]),
          Command(
            "show",
            about="Print the durable session JSON for <id>.",
            options=[dir_option()],
            positionals=[PositionArg("id", about="Session id.")],
          ),
          Command(
            "compact",
            about="Append a summary to <id> covering a sequence range.",
            options=[
              dir_option(),
              OptionArg(
                "file",
                long="file",
                default_values=[""],
                about="Read summary text from this file.",
              ),
              OptionArg(
                "from",
                long="from",
                default_values=[""],
                about="First event sequence covered by the summary.",
              ),
              OptionArg(
                "to",
                long="to",
                default_values=[""],
                about="Last event sequence covered by the summary.",
              ),
            ],
            positionals=[PositionArg("id", about="Session id.")],
          ),
          Command(
            "fork",
            about="Copy <id> into a new session that continues from its last finished turn.",
            flags=[
              FlagArg(
                "inherit-system-prompt",
                long="inherit-system-prompt",
                about="Use the source session's saved base prompt when available and keep it with the fork.",
              ),
            ],
            options=[
              dir_option(),
              ..prompt_options(),
              OptionArg(
                "as",
                long="as",
                about="Id of the new session; generated when omitted.",
              ),
              OptionArg(
                "through",
                long="through",
                about="Copy only up to the turn that ended at this event sequence.",
              ),
              OptionArg(
                "notice",
                long="notice",
                about="Text the fork's notice carries after its standard part, for what the caller knows of the fork's environment.",
              ),
            ],
            positionals=[PositionArg("id", about="Session id.")],
          ),
        ],
      ),
    ],
    subcommand_required=true,
    disable_help_subcommand=true,
  )
}
