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

///|
test "domestic web hides MCP connectors tab and blocks CloudConnectors" {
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
  assert_false(
    available_settings_sections(
      false,
      false,
      true,
      connectors=!domestic_web.is_domestic_web(),
    ).contains(Connectors),
  )
  assert_true(
    available_settings_sections(
      false,
      false,
      true,
      connectors=!global_web.is_domestic_web(),
    ).contains(Connectors),
  )
  let (_, opened_cn) = update(
    dispatch,
    OpenSettingsAt(Connectors),
    domestic_web,
  )
  assert_true(opened_cn.settings_section is General)
  assert_false(opened_cn.settings_connectors_visible())
  let (_, first) = update(
    dispatch,
    CloudConnectors(domestic_web.cloud.epoch, Refresh),
    domestic_web,
  )
  let (_, second) = update(
    dispatch,
    CloudConnectors(domestic_web.cloud.epoch, Refresh),
    domestic_web,
  )
  assert_true(first.cloud_connectors == domestic_web.cloud_connectors)
  assert_true(first == second)
  let (_, direct_connectors) = update_msg(
    dispatch,
    CloudConnectors(domestic_web.cloud.epoch, Refresh),
    domestic_web,
  )
  assert_true(direct_connectors == domestic_web)
}

///|
test "domestic web hides GitHub import and GitHub right panel" {
  let dispatch = test_dispatch()
  let account = cloud_skills_test_account("ts_cn")
  let domestic_web = {
    ..hostless_test_model(),
    domestic_site: true,
    account: Some(account),
    select_menu: Some(
      TrayProjectMenu(
        query="",
        github_open=false,
        owner_open=false,
        hover_seq=0,
      ),
    ),
  }
  let global_web = { ..domestic_web, domestic_site: false, }

  // Project tray cannot open the GitHub import subpane on domestic web.
  let (_, tray_cn) = update(
    dispatch,
    SessionTray(SetProjectGithubOpen(true)),
    domestic_web,
  )
  let (_, tray_cn_again) = update(
    dispatch,
    SessionTray(SetProjectGithubOpen(true)),
    domestic_web,
  )
  assert_true(
    tray_cn.select_menu
    is Some(TrayProjectMenu(query="", github_open=false, ..)),
  )
  assert_true(tray_cn.github_import is None)
  assert_true(tray_cn == tray_cn_again)

  // Direct GithubImport(Show) is blocked on domestic web.
  let (_, import_cn) = update(dispatch, GithubImport(Show), domestic_web)
  let (_, import_cn_again) = update(dispatch, GithubImport(Show), domestic_web)
  assert_true(import_cn.github_import is None)
  assert_true(import_cn == import_cn_again)
  let (_, direct_import) = update_msg(
    dispatch,
    GithubImport(Show),
    domestic_web,
  )
  assert_true(direct_import == domestic_web)

  // Right panel hides GitHub tab and GithubRequested is blocked on domestic web.
  assert_true(
    domestic_web.right_panel_input() != global_web.right_panel_input(),
  )
  let (_, gh_cn) = update(dispatch, GithubRequested, domestic_web)
  let (_, gh_cn_again) = update(dispatch, GithubRequested, domestic_web)
  assert_false(gh_cn.dock_state().active is Some(Github))
  assert_true(gh_cn == gh_cn_again)
  let (_, direct_gh) = update_msg(dispatch, GithubRequested, domestic_web)
  assert_true(direct_gh == domestic_web)

  // Domestic web skips GitHub scope reconciliation so inline PR review stays off.
  let with_host_cn = {
    ..test_model(),
    is_desktop: false,
    domestic_site: true,
    right_panel_open: true,
  }
  let (_, reconciled_cn) = update(dispatch, ToggleRightPanel, with_host_cn)
  assert_true(reconciled_cn.github.scope is None)
}

///|
test "domestic Cloud renders ICP and support filing footer with or without an account while overseas omits it" {
  let dispatch = test_dispatch()
  let domestic_host = is_icp_filing_host(desktop=false, Some("moonbit365.cn"))
  let overseas_host = is_icp_filing_host(desktop=false, Some("moonbit365.com"))
  assert_true(domestic_host)
  assert_false(overseas_host)
  let cloud_home_location = @routes.parse("/cloud").to_option()
  let signed_out_domestic = {
    ..hostless_test_model(),
    domestic_site: true,
    show_icp_filing: domestic_host,
    account: None,
    selected_conversation: None,
    navigation: {
      ..hostless_test_model().navigation,
      location: cloud_home_location,
    },
  }
  let signed_out_overseas = {
    ..signed_out_domestic,
    domestic_site: false,
    show_icp_filing: overseas_host,
  }
  assert_true(signed_out_domestic.cloud_icp_filing_visible())
  assert_false(signed_out_overseas.cloud_icp_filing_visible())
  let signed_out_footer = cloud_icp_filing_view(signed_out_domestic)
  assert_true(signed_out_footer != @html.nothing)
  assert_true(cloud_icp_filing_view(signed_out_overseas) == @html.nothing)
  let signed_in_domestic = {
    ..integrated_cloud_model(),
    is_desktop: false,
    domestic_site: true,
    show_icp_filing: domestic_host,
  }
  let signed_in_overseas = {
    ..signed_in_domestic,
    domestic_site: false,
    show_icp_filing: overseas_host,
  }
  assert_true(signed_in_domestic.cloud_icp_filing_visible())
  assert_false(signed_in_overseas.cloud_icp_filing_visible())
  assert_true(cloud_icp_filing_view(signed_in_domestic) != @html.nothing)
  assert_true(cloud_icp_filing_view(signed_in_overseas) == @html.nothing)
  let (_, draft_domestic) = update(
    dispatch,
    CloudAction(@cloud.Create),
    signed_in_domestic,
  )
  assert_true(cloud_icp_filing_view(draft_domestic) != @html.nothing)
  let non_cloud_domestic = {
    ..test_model(),
    is_desktop: false,
    domestic_site: true,
    show_icp_filing: domestic_host,
  }
  assert_false(non_cloud_domestic.cloud_icp_filing_visible())
  assert_true(cloud_icp_filing_view(non_cloud_domestic) == @html.nothing)
}
