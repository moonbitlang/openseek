///|
/// Whitebox coverage for the host ops that the endpoint catalog in `host.mbt`
/// dispatches: the native UI-language preference.
/// They are package-private because the host ops are reached through their
/// endpoints, not from another package.

///|
async test "native language preference survives independent reads and rejects invalid writes" {
  let dir = @fs.tmpdir(prefix="openseek-ui-language-")
  defer @fs.remove(dir, recursive=true)
  assert_eq(read_ui_language(Some(dir)).language, None)
  write_ui_language(Some(dir), { language: Some("zh-Hans"), }) |> ignore
  assert_eq(read_ui_language(Some(dir)).language, Some("zh-Hans"))
  let rejected = try {
    write_ui_language(Some(dir), { language: Some("unknown"), }) |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
  assert_eq(read_ui_language(Some(dir)).language, Some("zh-Hans"))
  write_ui_language(Some(dir), { language: Some("en"), }) |> ignore
  assert_eq(read_ui_language(Some(dir)).language, Some("en"))
  write_ui_language(Some(dir), { language: Some("ja"), }) |> ignore
  assert_eq(read_ui_language(Some(dir)).language, Some("ja"))
  write_ui_language(Some(dir), { language: Some("zh-Hant"), }) |> ignore
  assert_eq(read_ui_language(Some(dir)).language, Some("zh-Hant"))
  write_ui_language(Some(dir), { language: Some("es"), }) |> ignore
  assert_eq(read_ui_language(Some(dir)).language, Some("es"))
  write_ui_language(Some(dir), { language: None, }) |> ignore
  assert_eq(read_ui_language(Some(dir)).language, None)
}

///|
async test "native preference read reports corrupt files" {
  let dir = @fs.tmpdir(prefix="openseek-ui-language-")
  defer @fs.remove(dir, recursive=true)
  @fs.write_text(dir + "/ui-language.json", "{broken")
  let rejected = try {
    read_ui_language(Some(dir)) |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
}

///|
async test "native preference read propagates filesystem errors" {
  let dir = @fs.tmpdir(prefix="openseek-ui-language-")
  defer @fs.remove(dir, recursive=true)
  // A directory at the preference path is a read failure, not an absent choice.
  @fs.mkdir(dir + "/ui-language.json")
  try read_ui_language(Some(dir)) catch {
    _ => ()
  } noraise {
    _ => fail("expected preference read failure for a directory")
  }
  // A non-directory ancestor must not be mistaken for a missing preference.
  let file = dir + "/not-a-directory"
  @fs.write_text(file, "ordinary file")
  try read_ui_language(Some(file)) catch {
    _ => ()
  } noraise {
    _ => fail("expected preference read failure for a non-directory ancestor")
  }
}

///|
async test "host skills endpoints isolate bundled_resources and surface non-directory skills errors as typed replies" {
  let root = @fs.tmpdir(prefix="host-skills-resources-")
  defer @fs.remove(root, recursive=true)
  let user_dir = @pathx.Path("\{root}/user-skills")
  let share = "\{root}/share"
  @fs.mkdir("\{share}/skills/moonbitlang-typst", recursive=true)
  @fs.write_text(
    "\{share}/skills/moonbitlang-typst/SKILL.md",
    "---\nname: typst\ndescription: Bundled.\n---\nBody\n",
    create_mode=CreateOrTruncate,
  )
  let manager = @engine.new_engine_actor("unused").manager()
  let disabled_state = new_host_state(
    "unused",
    global_skills_dir=user_dir,
    bundled_resources=Disabled,
  )
  let disabled_ep = endpoints(disabled_state, HostConnection(), manager, () => {
    ()
  })
  let list_ep = disabled_ep.filter(ep => ep.name() == "skills.installed")[0]
  assert_eq(list_ep.invoke({}), { "skills": [], "builtin_errors": [] })
  let bundled_state = new_host_state(
    "unused",
    global_skills_dir=user_dir,
    bundled_resources=Bundled(share),
  )
  let bundled_ep = endpoints(bundled_state, HostConnection(), manager, () => ())
  let bundled_list = bundled_ep.filter(ep => ep.name() == "skills.installed")[0]
  guard bundled_list.invoke({})
    is { "skills": [skill], "builtin_errors": [], .. } else {
    fail("expected one bundled skill")
  }
  assert_true(skill is { "id": "moonbitlang-typst", "builtin": true, .. })
  // Corrupt share/skills (regular file instead of directory) yields typed error replies.
  let bad_share = "\{root}/bad-share"
  @fs.mkdir(bad_share, recursive=true)
  @fs.write_text(
    "\{bad_share}/skills",
    "not-a-dir",
    create_mode=CreateOrTruncate,
  )
  let bad_state = new_host_state(
    "unused",
    global_skills_dir=user_dir,
    bundled_resources=Bundled(bad_share),
  )
  let bad_ep = endpoints(bad_state, HostConnection(), manager, () => ())
  let bad_list = bad_ep.filter(ep => ep.name() == "skills.installed")[0]
  assert_true(bad_list.invoke({}) is { "error": String(_), .. })
}

///|
async test "builtin_skills_dir waits for in-flight share sync gate before reading skills" {
  let root = @fs.tmpdir(prefix="host-skills-sync-gate-")
  defer @fs.remove(root, recursive=true)
  let user_dir = @pathx.Path("\{root}/user-skills")
  let share = "\{root}/share"
  let manager = @engine.new_engine_actor("unused").manager()
  let state = new_host_state(
    "unused",
    global_skills_dir=user_dir,
    bundled_resources=Bundled(share),
  )
  state.begin_share_sync()
  let ep = endpoints(state, HostConnection(), manager, () => ())
  let list_ep = ep.filter(item => item.name() == "skills.installed")[0]
  let reply : @async.Queue[Json] = Queue(kind=Unbounded)
  @async.with_task_group(group => {
    group.spawn_bg(() => reply.put(list_ep.invoke({})))
    @async.pause()
    // Populate `share/skills` while the caller is suspended on `wait_bundled_share`.
    @fs.mkdir("\{share}/skills/moonbitlang-typst", recursive=true)
    @fs.write_text(
      "\{share}/skills/moonbitlang-typst/SKILL.md",
      "---\nname: typst\ndescription: Bundled.\n---\nBody\n",
      create_mode=CreateOrTruncate,
    )
    state.finish_share_sync()
    guard reply.get() is { "skills": [skill], "builtin_errors": [], .. } else {
      fail("expected skills.installed to observe synced bundled skill")
    }
    assert_true(skill is { "id": "moonbitlang-typst", "builtin": true, .. })
  })
}
