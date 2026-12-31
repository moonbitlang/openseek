///|
test "shows_review_git_layout matches tree_pane ExplorerChanges visibility" {
  let root = @resource.of_path(@interop.ChannelId::Local, "/work").unwrap()
  let ready_ctx : Ctx = {
    locale: English,
    cloud_files: None,
    cloud_artifacts: None,
    cloud_scheduled: false,
    cloud_overview_open: false,
    feedback_enabled: true,
    owner: @interop.Host({ channel: @interop.ChannelId::Local, session: "s1", }),
    request_epoch: 0,
    watch_namespace: "s1",
    model: "deepseek-v4-flash",
    thinking: None,
    placement: Some(@interop.WorkspaceRoot(root~)),
    dark_mode: false,
    tree_layout: BottomPanel,
    narrow: false,
    panel_open: false,
    open_files: [],
    preview_files: [],
    preview_rechecks: [],
    active_file: None,
    open_history_diffs: [],
    active_history_diff: None,
    github: @github.State::empty(),
  }
  let changes_state = { ..State::empty(), explorer_mode: ExplorerChanges, }
  assert_true(shows_review_git_layout(changes_state, ready_ctx))

  let files_state = { ..State::empty(), explorer_mode: ExplorerFiles, }
  assert_false(shows_review_git_layout(files_state, ready_ctx))

  let empty_session_ctx = {
    ..ready_ctx,
    owner: @interop.Host({ channel: @interop.ChannelId::Local, session: "", }),
  }
  assert_false(shows_review_git_layout(changes_state, empty_session_ctx))

  let waiting_ctx = { ..ready_ctx, placement: None, }
  assert_false(shows_review_git_layout(changes_state, waiting_ctx))

  let missing_ctx = {
    ..ready_ctx,
    placement: Some(@interop.MissingWorktree(project=root, name="wt")),
  }
  assert_false(shows_review_git_layout(changes_state, missing_ctx))
}
