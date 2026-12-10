///|
/// Assemble the selected prompt, project instructions, skills, and workspace
/// environment in cache-friendly order.
pub async fn configured_system_prompt(
  matches : @argparse.Matches,
  model : @deepseek.Model,
  base_prompt? : String,
  workspace_root~ : String = ".",
  session_scratch_dir? : String,
  resources~ : @resources.Resources = @resources.default,
) -> String {
  let (base_path, addendum_path) = match matches {
    {
      values: {
        "system-prompt-file": [base_path, ..],
        "system-prompt-addendum-file": [addendum_path, ..],
        ..
      },
      ..
    } => (base_path, addendum_path)
    _ => fail("missing parsed system-prompt defaults")
  }
  let prompt = StringBuilder()
  // The environment section goes LAST: DeepSeek's context cache matches on
  // request prefixes, and the cwd is the only per-project variable in the
  // prompt. Base and addendum are byte-identical across projects (and across
  // an eval harness's N concurrent trial workspaces testing one addendum),
  // so ordering them first keeps the whole shared text cache-hittable; the
  // end position also gives the grounding instruction recency weight.
  let base = if base_prompt is Some(text) {
    text
  } else if base_path == "" {
    @prompt.system_prompt_for_model(model)
  } else {
    @fs.read_text(@workspace_path.resolve(workspace_root, base_path))
  }
  prompt <+ "\{base}"
  if addendum_path != "" {
    let addendum = @fs.read_text(
      @workspace_path.resolve(workspace_root, addendum_path),
    )
    prompt <+ "\n\n\{addendum}"
  }
  // The runtime environment block appended to every system prompt — including
  // a `--system-prompt-file` override, since grounding describes the process,
  // not the prompt content. Without it the model has no idea where it is and
  // guesses: in a five-run benchmark batch one agent passed
  // `cwd="/workspace"` on its very first call, then explored the parent
  // directory, found a concurrent sibling run's files, and adopted that
  // workspace wholesale. A durable session stores the prompt at creation, so
  // the recorded directory is where the session was started — resume it from
  // the same project root.
  //
  // The resource directory and its layout describe the running installation,
  // independently of the selected base prompt.
  let target = if workspace_root == "" { "." } else { workspace_root }
  let cwd = @fs.realpath(target) catch { _ => target }
  let outline = dir_outline(cwd).unwrap_or(
    "(empty directory): use `moon new` to create a new project here",
  )
  let environment_block =
    $|## Environment
    $|
    $|Working directory: \{cwd}
    $|Relative paths resolve against it; treat it as the workspace root and stay inside it.
    $|Parent and sibling directories belong to other projects. Never pass a cwd you have not verified exists.
    $|Project layout (directories; hidden, build, and vendored dirs omitted):
    $|\{outline}
  prompt <+ "\n\n\{environment_block}"
  if session_scratch_dir is Some(dir) {
    prompt <+
      "\n\nSession scratch directory: \{Json(dir).stringify()} (read/write; helper scripts and cross-call files; allowed outside the workspace)."
  }
  if resources.directory() is Some(dir) {
    let layout = resource_layout(resources.list())
    prompt <+
      $|
      $|
      $|Bundled resources: \{dir}
      $|
      $|Directory layout relative to `Bundled resources`:
      $|
      $|```text
      $|\{layout}
      $|```
  }
  let agents_section = agents_prompt_section(cwd)
  if agents_section is Some(section) {
    prompt <+ "\n\n\{section}"
  }
  let memory_section = memory_prompt_section(cwd)
  if memory_section is Some(section) {
    prompt <+ "\n\n\{section}"
  }
  // Workspace skills join the per-project tail after the environment
  // section: like the cwd they vary per project (and change when skills are
  // edited), so they must sit after all globally shared text to keep it
  // prefix-cache hittable.
  let skills_section = @agent_skill.skills_prompt_section(
    skill_library(matches, workspace_root~, resources~),
  )
  if skills_section is Some(section) {
    prompt <+ "\n\n\{section}"
  }
  prompt.to_string()
}

///|
/// Read only the workspace's `AGENTS.md`; ancestor directories may be outside
/// the caller's filesystem policy. Missing files are optional, but I/O errors
/// must remain visible.
async fn agents_prompt_section(workspace_root : String) -> String? {
  let path = @workspace_path.join_child(workspace_root, "AGENTS.md")
  guard @fs.exists(path) && @fs.kind(path) is Regular else { return None }
  // AGENTS files may start with a UTF-8 BOM; keep only the document text.
  let content = @utf8.decode(@fs.read_binary(path), ignore_bom=true)
  Some(
    "Project-specific instructions and guidelines:\n\n<project_instructions path=\"\{path}\">\n\{content}\n</project_instructions>",
  )
}

///|
/// Hard startup injection caps for `.openseek/memory/MEMORY.md`: whichever
/// ceiling is reached first stops inclusion so durable memory cannot silently
/// bloat every new turn's prompt.
const MemoryMaxLines : Int32 = 200

///|
const MemoryMaxBytes : Int32 = 16_384

///|
priv struct TruncatedMemory {
  body : String
  truncated : Bool
  shown_lines : Int32
  used_bytes : Int32
  total_lines : Int32
  total_bytes : Int32
}

///|
/// Truncate `content` to at most `max_lines` lines and `max_bytes` UTF-8 bytes
/// without ever splitting a UTF-8 codepoint.
fn truncate_memory(
  content : String,
  max_lines~ : Int32,
  max_bytes~ : Int32,
) -> TruncatedMemory {
  let lines = [ for line in content.split("\n") => line.to_owned() ]
  let total_lines = lines.length()
  let total_bytes = @utf8.encode(content).length()
  let out = StringBuilder()
  let mut shown_lines = 0
  let mut used_bytes = 0
  let mut truncated = false
  for line in lines {
    if shown_lines >= max_lines {
      truncated = true
      break
    }
    let sep_bytes = if shown_lines > 0 { 1 } else { 0 }
    let line_bytes = @utf8.encode(line).length()
    if used_bytes + sep_bytes + line_bytes <= max_bytes {
      if shown_lines > 0 {
        out.write_char('\n')
        used_bytes += 1
      }
      out.write_string(line)
      used_bytes += line_bytes
      shown_lines += 1
    } else {
      if shown_lines == 0 {
        // First line alone exceeds budget: take as many whole chars as fit.
        for ch in line {
          let ch_bytes = @utf8.encode(ch.to_string()).length()
          if used_bytes + ch_bytes > max_bytes {
            break
          }
          out.write_char(ch)
          used_bytes += ch_bytes
        }
        shown_lines = 1
      }
      truncated = true
      break
    }
  }
  {
    body: out.to_string(),
    truncated,
    shown_lines,
    used_bytes,
    total_lines,
    total_bytes,
  }
}

///|
/// Read the workspace's durable memory index (`.openseek/memory/MEMORY.md`),
/// bounded to `MemoryMaxLines` lines and `MemoryMaxBytes` UTF-8 bytes.
/// Missing files, directories, and blank files are omitted.
async fn memory_prompt_section(workspace_root : String) -> String? {
  let path = @workspace_path.join_child(
    @workspace_path.join_child(
      @workspace_path.join_child(workspace_root, ".openseek"),
      "memory",
    ),
    "MEMORY.md",
  )
  guard @fs.exists(path) && @fs.kind(path) is Regular else { return None }
  let content = @utf8.decode(@fs.read_binary(path), ignore_bom=true)
  guard !content.trim().is_empty() else { return None }
  let slice = truncate_memory(
    content,
    max_lines=MemoryMaxLines,
    max_bytes=MemoryMaxBytes,
  )
  let tail = if slice.truncated {
    "\n[truncated at \{slice.shown_lines} line(s), \{slice.used_bytes} UTF-8 bytes of \{slice.total_lines} line(s) / \{slice.total_bytes} bytes; read the full file on demand with @builtin/read.mbtx]"
  } else {
    ""
  }
  Some(
    (
      $|Project memory index (read linked files under `.openseek/memory/` such as `topics/*.md` or `skills/*/SKILL.md` on demand with `@builtin/read.mbtx`; verify recalled facts against current code before acting):
      $|
      $|<project_memory path="\{path}">
      $|\{slice.body}\{tail}
      $|</project_memory>
    ),
  )
}

///|
fn global_skills_dir_for_home(value : String?) -> String? {
  let home = value.unwrap_or("").trim()
  if home.is_empty() {
    None
  } else {
    Some("\{home}/.openseek/skills")
  }
}

///|
/// The user-level skills default: `USERPROFILE` on Windows, `HOME` everywhere
/// else — a Windows `HOME` may be a Git Bash/MSYS translation of it.
fn default_global_skills_dir() -> String? {
  if @async.platform is Windows &&
    global_skills_dir_for_home(@env.get_env_var("USERPROFILE")) is Some(dir) {
    return Some(dir)
  }
  global_skills_dir_for_home(@env.get_env_var("HOME"))
}

///|
fn skill_entry_id(skill : @agent_skill.Skill) -> String? {
  let path = @path.Path(skill.path())
  guard path.basename() == "SKILL.md" else { return None }
  let entry = path.dirname().basename().to_owned()
  if entry.is_empty() {
    None
  } else {
    Some(entry)
  }
}

///|
/// The skills this agent has: bundled built-ins from `resources.skills_dir()`,
/// then those of each `--skills-dir`, then the user-level library
/// (`--global-skills-dir`, defaulting to `$HOME/.openseek/skills` or
/// `%USERPROFILE%/.openseek/skills` when empty, skipping any directory whose
/// name is reserved by the bundled built-ins), then the workspace library under
/// `.openseek/skills`, listing `<name>/SKILL.md` layouts. A later library
/// shadows a same-named skill of an earlier one, so a project can specialize a
/// shared playbook. Empty or absent directories hold nothing — and eval
/// harnesses point the user-level library at a path inside the trial workspace
/// and disable bundled resources so the developer's own libraries never leak
/// into trials. The system prompt advertises these, and the MCP servers a skill
/// brings come from them.
pub async fn skill_library(
  matches : @argparse.Matches,
  workspace_root~ : String,
  resources~ : @resources.Resources = @resources.default,
) -> Array[@agent_skill.Skill] {
  let global_dir = match matches.values.get("global-skills-dir") {
    Some([dir, ..]) if dir != "" =>
      Some(@workspace_path.resolve(workspace_root, dir))
    _ => default_global_skills_dir()
  }
  let mut skills : Array[@agent_skill.Skill] = []
  let reserved_ids : Set[String] = Set([])
  if resources.skills_dir() is Some(dir) {
    let builtins = @agent_skill.discover_skills(dir)
    for skill in builtins {
      if skill_entry_id(skill) is Some(id) {
        reserved_ids.insert(id)
      }
    }
    skills = builtins
  }
  for dir in @options.skills_dirs(matches) {
    skills = @agent_skill.merge_skills(
      skills,
      overrides=@agent_skill.discover_skills(
        @workspace_path.resolve(workspace_root, dir),
      ),
    )
  }
  if global_dir is Some(dir) {
    let global_skills = @agent_skill.discover_skills(dir).filter(skill => {
      match skill_entry_id(skill) {
        Some(id) => !reserved_ids.contains(id)
        None => true
      }
    })
    skills = @agent_skill.merge_skills(skills, overrides=global_skills)
  }
  @agent_skill.merge_skills(
    skills,
    overrides=@agent_skill.discover_skills(
      @workspace_path.resolve(workspace_root, ".openseek/skills"),
    ),
  )
}
