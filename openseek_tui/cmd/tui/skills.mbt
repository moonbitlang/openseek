///|
/// `/skills` — inspect installed workspace and global skills.
fn handle_skills_command(arguments : String, cmds : Array[Cmd]) -> Unit {
  if arguments.is_blank() {
    cmds.push(ListSkills)
  } else {
    cmds.push(AppendItem(Error("/skills does not accept arguments")))
  }
}

///|
/// Render a concise summary of global and workspace skills plus any built-in
/// sync status.
async fn format_skills_summary(
  cwd~ : String,
  library_dir~ : String?,
  syncing~ : Bool,
  builtin_errors~ : Array[@skill_library.BuiltinSkillError],
) -> String {
  let workspace_dir = if cwd.has_suffix("/") || cwd.has_suffix("\\") {
    "\{cwd}.openseek/skills"
  } else {
    "\{cwd}/.openseek/skills"
  }
  let workspace = @agent_skill.discover_skills(workspace_dir)
  let (global, global_error) : (Array[@skill_library.InstalledSkill], String?) = match
    library_dir {
    Some(dir) =>
      try @skill_library.installed_skills(library_dir=dir) catch {
        error => ([], Some("\{error}"))
      } noraise {
        skills => (skills, None)
      }
    None => ([], None)
  }
  let lines : Array[String] = []
  if !workspace.is_empty() {
    lines.push("Workspace skills (\{workspace_dir}):")
    for skill in workspace {
      let desc = if skill.description().is_empty() {
        ""
      } else {
        " — \{skill.description()}"
      }
      lines.push("  - \{skill.name()}\{desc}")
    }
  }
  if global_error is Some(error) {
    let header = match library_dir {
      Some(dir) => "Global skills (\{dir}):"
      None => "Global skills:"
    }
    lines.push("\{header} unavailable (\{error})")
  } else if !global.is_empty() {
    let header = match library_dir {
      Some(dir) => "Global skills (\{dir}):"
      None => "Global skills:"
    }
    lines.push(header)
    for skill in global {
      let tags : Array[String] = []
      if skill.registry is Some(identity) && @skill_library.is_builtin(identity) {
        tags.push("built-in")
      }
      if !skill.enabled {
        tags.push("disabled")
      }
      let tag_text = if tags.is_empty() {
        ""
      } else {
        let joined = tags.join(", ")
        " [\{joined}]"
      }
      let desc = if skill.description.is_empty() {
        ""
      } else {
        " — \{skill.description}"
      }
      lines.push("  - \{skill.name}\{tag_text}\{desc}")
    }
  }
  if lines.is_empty() {
    lines.push("No skills installed.")
  }
  if syncing {
    lines.push("Built-in skills sync in progress…")
  }
  if !builtin_errors.is_empty() {
    lines.push("Built-in skill sync errors:")
    for err in builtin_errors {
      lines.push("  - \{err.registry.module_name}: \{err.message}")
    }
  }
  lines.join("\n")
}
