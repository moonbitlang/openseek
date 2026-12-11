///|
test "domestic web hides the Skills entry and blocks OpenSkills" {
  let dispatch = test_dispatch()
  let account = cloud_skills_test_account("ts_cn")
  let domestic_web = {
    ..hostless_test_model(),
    domestic_site: true,
    account: Some(account),
  }
  let global_web = {
    ..hostless_test_model(),
    domestic_site: false,
    account: Some(account),
  }
  let desktop = {
    ..test_model(),
    is_desktop: true,
    domestic_site: true,
    account: Some(account),
  }
  assert_false(
    domestic_web.sidebar_component_input().tools.contains(@sidebar.SkillsTool),
  )
  assert_true(
    global_web.sidebar_component_input().tools.contains(@sidebar.SkillsTool),
  )
  assert_true(
    desktop.sidebar_component_input().tools.contains(@sidebar.SkillsTool),
  )
  let (_, first) = update(dispatch, OpenSkills, domestic_web)
  let (_, second) = update(dispatch, OpenSkills, domestic_web)
  assert_false(first.skills_dialog_open)
  assert_true(first.skills == domestic_web.skills)
  assert_true(first == second)
  let (_, direct) = update_msg(dispatch, OpenSkills, domestic_web)
  assert_true(direct == domestic_web)
}

///|
test "domestic web hides file sharing and conversation sharing while keeping HTML download" {
  let dispatch = test_dispatch()
  let account = cloud_skills_test_account("ts_cn")
  let base = { ..test_model(), is_desktop: false, account: Some(account), }
  let global_web = { ..base, domestic_site: false, }
  let domestic_web = { ..base, domestic_site: true, }
  assert_true(global_web.context_menu_input().share_files)
  assert_false(domestic_web.context_menu_input().share_files)
  let (_, shared_global) = update(
    dispatch,
    ShareFile("src/data.bin"),
    global_web,
  )
  assert_true(shared_global.file_share_dialog.is_open())
  let (_, shared_cn_first) = update(
    dispatch,
    ShareFile("src/data.bin"),
    domestic_web,
  )
  let (_, shared_cn_second) = update(
    dispatch,
    ShareFile("src/data.bin"),
    domestic_web,
  )
  assert_false(shared_cn_first.file_share_dialog.is_open())
  assert_true(
    shared_cn_first.file_share_dialog == domestic_web.file_share_dialog,
  )
  assert_true(shared_cn_first == shared_cn_second)
  let (_, direct_share) = update_msg(
    dispatch,
    ShareFile("src/data.bin"),
    domestic_web,
  )
  assert_true(direct_share == domestic_web)
  let source : @protocol.SessionExportPayload = {
    session: "s_cn",
    workspace: "/workspace",
    title: "CN chat",
    archived: false,
  }
  let (_, opened_cn) = update(dispatch, OpenExport(Local, source), domestic_web)
  let (_, ignored_share) = update(
    dispatch,
    ExportDialog(@export_dialog.Share),
    opened_cn,
  )
  assert_true(ignored_share == opened_cn)
  let (_, downloading) = update(
    dispatch,
    ExportDialog(@export_dialog.Download),
    opened_cn,
  )
  assert_true(downloading.export_dialog != opened_cn.export_dialog)
}
