///|
async fn write_skill(path : String, text : String) -> Unit {
  @fs.write_text(path, text, create_mode=CreateOrTruncate)
}

///|
async test "discovery reads SKILL.md directories only, sorted" {
  @vfs.with_tmpdir(prefix="openseek-skills-", dir => {
    @fs.mkdir("\{dir}/zeta", recursive=true)
    write_skill(
      "\{dir}/zeta/SKILL.md",
      (
        #|---
        #|name: zeta-protocol
        #|description: How to zeta.
        #|---
        #|Body text.
      ),
    )
    @fs.mkdir("\{dir}/alpha", recursive=true)
    write_skill(
      "\{dir}/alpha/SKILL.md",
      (
        #|---
        #|description: Alpha steps.
        #|---
        #|Steps.
      ),
    )
    // No frontmatter at all: still listed under its directory name.
    @fs.mkdir("\{dir}/bare", recursive=true)
    write_skill("\{dir}/bare/SKILL.md", "Just instructions, no header.")
    // A dotted directory name survives intact ("node.js", not "node").
    @fs.mkdir("\{dir}/node.js", recursive=true)
    write_skill("\{dir}/node.js/SKILL.md", "Node skill body.")
    // A non-skill directory and a stray file are ignored.
    @fs.mkdir("\{dir}/not-a-skill", recursive=true)
    write_skill("\{dir}/notes.txt", "not markdown")
    // Disabled entries remain installed, one level below the discovery root.
    @fs.mkdir("\{dir}/.disabled/hidden", recursive=true)
    write_skill("\{dir}/.disabled/hidden/SKILL.md", "Disabled directory skill.")
    let skills = @agent_skill.discover_skills(dir)
    assert_eq(skills.length(), 4)
    let prompt = @agent_skill.skills_prompt_section(skills).unwrap()
    // Sorted by name (String order is length-first, so "bare" precedes
    // "alpha"); the SKILL.md layout names itself after its directory
    // ("node.js", not "node").
    inspect(
      prompt,
      content=(
        $|## Skills
        $|
        $|Reusable skills are available. When a task matches one, read its file through mbtx (filename="@builtin/read.mbtx", args=[the file path]) BEFORE doing the work, then follow it. Listed skill files are pre-approved reads even when they sit outside the working directory.
        $|- bare — (no description) (file: \{dir}/bare/SKILL.md)
        $|- alpha — Alpha steps. (file: \{dir}/alpha/SKILL.md)
        $|- node.js — (no description) (file: \{dir}/node.js/SKILL.md)
        $|- zeta-protocol — How to zeta. (file: \{dir}/zeta/SKILL.md)
      ),
    )
  })
}

///|
async test "a malformed frontmatter never hides the skill" {
  @vfs.with_tmpdir(prefix="openseek-skills-malformed-", dir => {
    // An unclosed header and invalid YAML both list the skill under its
    // directory name.
    @fs.mkdir("\{dir}/open", recursive=true)
    write_skill(
      "\{dir}/open/SKILL.md",
      (
        #|---
        #|name: not-a-header
        #|Body without a closing fence.
      ),
    )
    @fs.mkdir("\{dir}/broken", recursive=true)
    write_skill(
      "\{dir}/broken/SKILL.md",
      (
        #|---
        #|name: [unclosed
        #|---
      ),
    )
    let skills = @agent_skill.discover_skills(dir)
    assert_eq(skills.map(skill => skill.name()), ["open", "broken"])
    assert_eq(skills.map(skill => skill.description()), ["", ""])
  })
}

///|
test "frontmatter reads YAML as the registry publishes it" {
  // Quotes, comments and block scalars are YAML syntax, not part of values;
  // a nested `name` belongs to its own mapping.
  assert_eq(
    @agent_skill.parse_frontmatter(
      (
        #|---
        #|name: "alpha" # the registry name
        #|description: >-
        #|  Folded across
        #|  two lines.
        #|metadata:
        #|  name: other
        #|---
        #|# body
      ),
      "fallback",
    ),
    ("alpha", "Folded across two lines."),
  )
  assert_eq(
    @agent_skill.parse_frontmatter(
      (
        #|---
        #|name: 'beta'
        #|description: |
        #|  Kept lines
        #|  become one.
        #|---
      ),
      "fallback",
    ),
    ("beta", "Kept lines become one."),
  )
  // Non-string values and blank names fall back.
  assert_eq(
    @agent_skill.parse_frontmatter(
      (
        #|---
        #|name: ""
        #|description: 42
        #|---
      ),
      "fallback",
    ),
    ("fallback", ""),
  )
  assert_eq(
    @agent_skill.parse_frontmatter("# no frontmatter", "fallback"),
    ("fallback", ""),
  )
}

///|
async test "workspace skills shadow same-named global skills on merge" {
  @vfs.with_tmpdir(prefix="openseek-skills-global-", global_dir => {
    @vfs.with_tmpdir(prefix="openseek-skills-workspace-", workspace_dir => {
      @fs.mkdir("\{global_dir}/deploy", recursive=true)
      write_skill(
        "\{global_dir}/deploy/SKILL.md",
        (
          #|---
          #|description: Generic deploy steps.
          #|---
        ),
      )
      @fs.mkdir("\{global_dir}/lint", recursive=true)
      write_skill("\{global_dir}/lint/SKILL.md", "Global lint steps.")
      @fs.mkdir("\{workspace_dir}/deploy", recursive=true)
      write_skill(
        "\{workspace_dir}/deploy/SKILL.md",
        (
          #|---
          #|description: This project's deploy steps.
          #|---
        ),
      )
      @fs.mkdir("\{workspace_dir}/triage", recursive=true)
      write_skill("\{workspace_dir}/triage/SKILL.md", "Workspace triage steps.")
      let merged = @agent_skill.merge_skills(
        @agent_skill.discover_skills(global_dir),
        overrides=@agent_skill.discover_skills(workspace_dir),
      )
      // "deploy" appears once — the workspace copy; "lint" survives from the
      // global library; everything stays name-sorted across both sources.
      assert_eq(merged.length(), 3)
      assert_eq(merged[0].name(), "lint")
      assert_eq(merged[0].path(), "\{global_dir}/lint/SKILL.md")
      assert_eq(merged[1].name(), "deploy")
      assert_eq(merged[1].description(), "This project's deploy steps.")
      assert_eq(merged[1].path(), "\{workspace_dir}/deploy/SKILL.md")
      assert_eq(merged[2].name(), "triage")
    })
  })
}

///|
async test "a missing skills directory is an empty library" {
  let skills = @agent_skill.discover_skills("/nonexistent/openseek-skills")
  assert_eq(skills.length(), 0)
  assert_true(@agent_skill.skills_prompt_section(skills) is None)
}

///|
test "state.json encoding is canonical and parsing validates schema" {
  let state = @agent_skill.State()
  for
    (id, enabled) in [
      ("zeta", false),
      ("alpha", true),
      ("node.js", false),
      ("b", false),
      ("aa", true),
    ] {
    state.set_enabled(id, enabled~)
  }
  let encoded = state.encode()
  // Lexicographical key order, indented, trailing newline.
  inspect(
    encoded,
    content=(
      #|{
      #|  "version": 1,
      #|  "skills": {
      #|    "aa": {
      #|      "enabled": true
      #|    },
      #|    "alpha": {
      #|      "enabled": true
      #|    },
      #|    "b": {
      #|      "enabled": false
      #|    },
      #|    "node.js": {
      #|      "enabled": false
      #|    },
      #|    "zeta": {
      #|      "enabled": false
      #|    }
      #|  }
      #|}
      #|
    ),
  )
  let parsed = @agent_skill.State::parse(encoded)
  assert_eq(parsed, state)
  assert_false(parsed.is_enabled("node.js"))
  assert_true(parsed.is_enabled("aa"))
  assert_true(parsed.is_enabled("unlisted"))
  assert_true(parsed.remove("node.js"))
  assert_false(parsed.remove("node.js"))
  assert_true(parsed.is_enabled("node.js"))
  // Empty state round-trips cleanly.
  let empty = @agent_skill.State().encode()
  inspect(
    empty,
    content=(
      #|{
      #|  "version": 1,
      #|  "skills": {}
      #|}
      #|
    ),
  )
  assert_eq(@agent_skill.State::parse(empty), State())
  // Invalid JSON, bad schema, and unsupported versions raise typed errors.
  let bad_json = try {
    ignore(@agent_skill.State::parse("{not json"))
    false
  } catch {
    InvalidJson(_) => true
    _ => false
  }
  assert_true(bad_json)
  for
    malformed in [
      "[]", "{}", "{\"version\":\"1\",\"skills\":{}}", "{\"version\":1.5,\"skills\":{}}",
      "{\"version\":1}", "{\"version\":1,\"skills\":[]}", "{\"version\":1,\"skills\":{\"a\":false}}",
      "{\"version\":1,\"skills\":{\"a\":{}}}", "{\"version\":1,\"skills\":{\"a\":{\"enabled\":\"no\"}}}",
    ] {
    let rejected = try {
      ignore(@agent_skill.State::parse(malformed))
      false
    } catch {
      InvalidSchema(_) => true
      _ => false
    }
    assert_true(rejected, msg="expected InvalidSchema for \{malformed}")
  }
  let bad_version = try {
    ignore(@agent_skill.State::parse("{\"version\":2,\"skills\":{}}"))
    false
  } catch {
    UnsupportedVersion(2) => true
    _ => false
  }
  assert_true(bad_version)
}

///|
async test "discover_skills filters entries disabled in state.json and degrades on bad state" {
  @vfs.with_tmpdir(prefix="openseek-skills-state-", dir => {
    // Directory skill whose frontmatter name differs from its directory id ("zeta").
    @fs.mkdir("\{dir}/zeta", recursive=true)
    write_skill(
      "\{dir}/zeta/SKILL.md",
      (
        #|---
        #|name: zeta-protocol
        #|description: How to zeta.
        #|---
        #|Body.
      ),
    )
    @fs.mkdir("\{dir}/keep", recursive=true)
    write_skill("\{dir}/keep/SKILL.md", "Keep me.")
    @fs.mkdir("\{dir}/node.js", recursive=true)
    write_skill("\{dir}/node.js/SKILL.md", "Node skill.")
    @fs.mkdir("\{dir}/alpha", recursive=true)
    write_skill("\{dir}/alpha/SKILL.md", "Alpha skill.")
    // Missing state.json leaves all skills visible and creates no state.json.
    assert_eq(@agent_skill.discover_skills(dir).length(), 4)
    assert_false(@fs.exists("\{dir}/\{@agent_skill.StateFile}"))
    // Filtering keys by directory id; explicit `enabled: true` stays visible,
    // `enabled: false` is omitted, and `state.json` itself is never listed.
    let state = @agent_skill.State()
    state.set_enabled("zeta", enabled=false)
    state.set_enabled("node.js", enabled=false)
    state.set_enabled("alpha", enabled=true)
    write_skill("\{dir}/\{@agent_skill.StateFile}", state.encode())
    let discovered = @agent_skill.discover_skills(dir)
    assert_eq(discovered.map(skill => skill.name()), ["keep", "alpha"])
    // Malformed state.json degrades gracefully rather than breaking discovery.
    write_skill("\{dir}/\{@agent_skill.StateFile}", "{broken json")
    assert_eq(@agent_skill.discover_skills(dir).length(), 4)
  })
}
