# agent_skill

Workspace skills: markdown playbooks the agent pulls into context on demand.

A skill is a `<name>/SKILL.md` markdown file under `.openseek/skills/` (with
optional companion files in the same directory) and optional frontmatter:

```markdown
---
name: release
description: How to cut a release of this project.
---
1. Bump the version in moon.mod
2. ...
```

The engine discovers skills at startup and appends a `## Skills` section to
the system prompt listing each skill's name, description, and path, with the
instruction to read the file through `mbtx` and `@builtin/read.mbtx` before doing matching work. The body stays
out of the prompt until the model decides it is relevant, so a large skill
library costs a few listing lines per request, not its full text. Frontmatter
is YAML, read the way the skill registry validates it when a skill is
published, so quoted values, comments and block-scalar descriptions list as
their YAML values. Missing, unclosed or malformed frontmatter falls back to the
directory name and an empty description; a missing directory is simply an empty
library.

Two libraries feed the listing: the user-level (global) one under
`$HOME/.openseek/skills` (`%USERPROFILE%/.openseek/skills` on Windows;
override with `--global-skills-dir` / `OPENSEEK_GLOBAL_SKILLS_DIR`) and the
workspace one under `.openseek/skills`. `merge_skills` combines them with
workspace skills shadowing same-named global ones, so a project can specialize
a shared playbook without renaming it.

A skills directory may also contain a `state.json` file
(`{"version": 1, "skills": {"<name>": {"enabled": false}}}`) recording per-skill
state by directory name. `discover_skills` omits entries with `"enabled": false`
while leaving their files in place, treats unlisted skills as enabled, and
degrades to all skills enabled if `state.json` is absent or malformed.
