///|
fn with_test_location_hostname(
  hostname : String,
  run : () -> Unit raise,
) -> Unit raise {
  let previous : @js.Value = @js.globalThis.get_with_string("location")
  defer @js.globalThis.set_with_string("location", previous)
  let location = @js.Value::from_json({
    "origin": "https://" + hostname,
    "hostname": hostname,
    "pathname": "/cloud/",
    "search": "",
  })
  @js.globalThis.set_with_string("location", location)
  run()
}

///|
test "initial_model detects moonbit365.cn only for browser pages" {
  with_test_location_hostname("moonbit365.cn", () => {
    assert_true(initial_model(desktop=false).is_domestic_site)
    assert_false(initial_model(desktop=true).is_domestic_site)
  })
  with_test_location_hostname("moonbit365.com", () => {
    assert_false(initial_model(desktop=false).is_domestic_site)
  })
}

///|
test "moonbit365.cn hides Skills management entry while keeping composer skill completion" {
  let skill = cloud_skills_test_item("typst", builtin=true)
  let cloud = {
    ..integrated_cloud_model(),
    is_desktop: false,
    cloud_skills: [skill],
    installed_skills: [skill],
  }
  assert_true(cloud.sidebar_tools().contains(SkillsTool))

  let domestic = { ..cloud, is_domestic_site: true, }
  assert_false(domestic.sidebar_tools().contains(SkillsTool))
  assert_eq(
    domestic.cloud_composer_input().unwrap().installed_skills.map(item => {
      item.id
    }),
    ["typst"],
  )

  let work_domestic = {
    ..test_model(),
    is_desktop: false,
    is_domestic_site: true,
    installed_skills: [skill],
  }
  assert_false(work_domestic.sidebar_tools().contains(SkillsTool))
  assert_eq(
    work_domestic.composer_input().installed_skills.map(item => item.id),
    ["typst"],
  )
}

///|
test "moonbit365.cn hides conversation export, import, and file share buttons while keeping Cloud file download" {
  // Cloud mode: export, import, and file share entries disappear; GitHub repo and file download stay.
  let cloud = { ..integrated_cloud_model(), is_desktop: false, }
  assert_true(
    cloud.chat_header_actions(cloud.chat_column()).contains(CloudExport),
  )
  assert_eq(
    cloud.sidebar_component_input().chat_sections[0].secondary_actions,
    [GithubRepository(disabled=false), ImportConversation(disabled=false)],
  )
  assert_true(cloud.context_menu_input().share_files)
  assert_true(cloud.context_menu_input().download_files)

  let domestic_cloud = { ..cloud, is_domestic_site: true, }
  assert_false(
    domestic_cloud
    .chat_header_actions(domestic_cloud.chat_column())
    .contains(CloudExport),
  )
  assert_eq(
    domestic_cloud.sidebar_component_input().chat_sections[0].secondary_actions,
    [GithubRepository(disabled=false)],
  )
  assert_false(domestic_cloud.context_menu_input().share_files)
  assert_true(domestic_cloud.context_menu_input().download_files)
  assert_true(domestic_cloud.right_panel_input() != cloud.right_panel_input())

  // Work mode: conversation export, project import, and file share entries disappear.
  let work = {
    ..test_model().replace_conversation({
      ..test_conversation(),
      messages: [
        {
          kind: User(content=Content([Text("Hello")])),
          ts: None,
          sequence: None,
        },
      ],
    }),
    is_desktop: false,
  }
  assert_true(
    work
    .chat_header_actions(work.chat_column())
    .any(action => action is HostExport(_)),
  )
  assert_true(sidebar_project_for_test(work).can_import)
  assert_true(work.context_menu_input().share_files)

  let domestic_work = { ..work, is_domestic_site: true, }
  assert_false(
    domestic_work
    .chat_header_actions(domestic_work.chat_column())
    .any(action => action is HostExport(_)),
  )
  assert_false(sidebar_project_for_test(domestic_work).can_import)
  assert_false(domestic_work.context_menu_input().share_files)
}
