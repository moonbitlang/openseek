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
test "domestic web hides share-link import while keeping JSON file import" {
  let dispatch = test_dispatch()
  let base = { ..integrated_cloud_model(), is_desktop: false, }
  let domestic_web = { ..base, domestic_site: true, }
  let global_web = { ..base, domestic_site: false, }
  let desktop = { ..base, is_desktop: true, domestic_site: true, }
  let (_, opened_cn) = update(dispatch, OpenCloudImport, domestic_web)
  assert_true(opened_cn.session_import_dialog.is_open())
  let (_, link_cn_first) = update(
    dispatch,
    SessionImport(LinkChanged("https://example/v1/shares/sh_a")),
    opened_cn,
  )
  let (_, link_cn_second) = update(
    dispatch,
    SessionImport(LinkChanged("https://example/v1/shares/sh_a")),
    opened_cn,
  )
  assert_true(link_cn_first == opened_cn)
  assert_true(link_cn_first == link_cn_second)
  let (_, direct_link_cn) = update_msg(
    dispatch,
    SessionImport(LinkChanged("https://example/v1/shares/sh_a")),
    opened_cn,
  )
  assert_true(direct_link_cn == opened_cn)
  let (_, import_link_cn) = update(
    dispatch,
    SessionImport(ImportLink),
    opened_cn,
  )
  assert_true(import_link_cn == opened_cn)
  let (_, import_file_cn) = update(
    dispatch,
    SessionImport(ImportFile("{}")),
    opened_cn,
  )
  assert_true(
    import_file_cn.session_import_dialog != opened_cn.session_import_dialog,
  )
  let (_, opened_global) = update(dispatch, OpenCloudImport, global_web)
  let (_, typed_global) = update(
    dispatch,
    SessionImport(LinkChanged("https://example/v1/shares/sh_a")),
    opened_global,
  )
  assert_true(
    typed_global.session_import_dialog != opened_global.session_import_dialog,
  )
  let (_, importing_global) = update(
    dispatch,
    SessionImport(ImportLink),
    typed_global,
  )
  assert_true(
    importing_global.session_import_dialog != typed_global.session_import_dialog,
  )
  let (_, opened_desktop) = update(dispatch, OpenCloudImport, desktop)
  let (_, typed_desktop) = update(
    dispatch,
    SessionImport(LinkChanged("https://example/v1/shares/sh_a")),
    opened_desktop,
  )
  assert_true(
    typed_desktop.session_import_dialog != opened_desktop.session_import_dialog,
  )
  let cn_form = opened_cn.session_import_dialog.native_form(
    opened_cn.locale,
    allow_share=!opened_cn.is_domestic_web(),
  )
  assert_true(cn_form.resolve("file", Some("{}")) is Some(ImportFile("{}")))
  assert_true(
    cn_form.resolve("link", Some("https://example/v1/shares/sh_a")) is None,
  )
  assert_true(cn_form.resolve("import", None) is None)
  let global_form = typed_global.session_import_dialog.native_form(
    typed_global.locale,
    allow_share=!typed_global.is_domestic_web(),
  )
  assert_true(
    global_form.resolve("link", Some("https://example/v1/shares/sh_a"))
    is Some(LinkChanged("https://example/v1/shares/sh_a")),
  )
  assert_true(global_form.resolve("import", None) is Some(ImportLink))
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
test "domestic Cloud shows operator details on the homepage and keeps the filing links in sessions" {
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
  assert_true(cloud_icp_filing_view(signed_out_overseas) == @html.nothing)
  let (_, guest) = account_loaded(
    dispatch,
    signed_out_domestic,
    signed_out_domestic.account_epoch,
    Ok(None),
  )
  let (_, guest_draft) = update_cloud(dispatch, @cloud.Create, guest)
  assert_true(
    guest_draft.is_guest && guest_draft.cloud_draft_identity() is Some(_),
  )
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
  let session = cloud_icp_filing_view(signed_in_domestic).render_to_string()
  assert_true(session.contains("https://beian.miit.gov.cn/"))
  assert_true(session.contains("mailto:support@moonbitlang.com"))
  assert_false(session.contains("tel:"))
  assert_true(cloud_icp_filing_view(signed_in_overseas) == @html.nothing)
  let (_, draft_domestic) = update(
    dispatch,
    CloudAction(@cloud.Create),
    signed_in_domestic,
  )
  for model in [signed_out_domestic, guest_draft, draft_domestic] {
    let home = cloud_icp_filing_view(model).render_to_string()
    assert_true(home.contains("深圳月比特科技有限公司"))
    assert_true(home.contains("AI 辅助编程"))
    assert_true(home.contains("深圳国际创新中心 B 座 1104"))
    assert_true(home.contains("tel:+8613923429458"))
    assert_true(home.contains("https://beian.miit.gov.cn/"))
    assert_true(home.contains("mailto:support@moonbitlang.com"))
  }
  let non_cloud_domestic = {
    ..test_model(),
    is_desktop: false,
    domestic_site: true,
    show_icp_filing: domestic_host,
  }
  assert_false(non_cloud_domestic.cloud_icp_filing_visible())
  assert_true(cloud_icp_filing_view(non_cloud_domestic) == @html.nothing)
}
