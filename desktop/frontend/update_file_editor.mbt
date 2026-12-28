///|
#derive(Eq)
priv struct PendingReviewContext {
  owner : @interop.ConversationIdentity
  navigation : Int32
  selection : @mention_context.ReviewChanges
}

///|
fn PendingReviewContext::is_current(
  self : PendingReviewContext,
  model : Model,
) -> Bool {
  let ctx = file_ctx(model)
  self.owner == ctx.owner &&
  self.navigation == model.file_panel.file_link_generation &&
  ctx
  .root()
  .map(root => if ctx.owner is @interop.Cloud(..) { "." } else { root.path }) ==
  Some(self.selection.source.workspace)
}

///|
fn open_review_context(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  selection : @mention_context.ReviewChanges,
) -> (@cmd.Cmd, Model) {
  let ctx = file_ctx(model)
  let owner = ctx.owner
  guard ctx
    .root()
    .map(root => if ctx.owner is @interop.Cloud(..) { "." } else { root.path }) ==
    Some(selection.source.workspace) else {
    return model.notify_notice(dispatch, ReviewSelectionUnavailable)
  }
  if model.file_panel.changes
    is @fileeditor.ChangeListReady(refreshing=false, ..) {
    return open_loaded_review_context(dispatch, model, selection)
  }
  let (command, opened) = open_explorer(dispatch, model, ExplorerChanges)
  (
    command,
    {
      ..opened,
      pending_review_context: Some({
        owner,
        navigation: opened.file_panel.file_link_generation,
        selection,
      }),
    },
  )
}

///|
fn finish_review_context_load(
  dispatch : @cmd.Emit[Msg],
  msg : @fileeditor.Msg,
  before : @fileeditor.State,
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard model.pending_review_context is Some(pending) &&
    pending.is_current(model) else {
    return (@cmd.none, model)
  }
  let (owner, generation, error) = match msg {
    ChangesLoaded(owner~, generation~, ..) => (owner, generation, None)
    ChangesFailed(owner~, generation~, message~) =>
      (owner, generation, Some(message))
    _ => return (@cmd.none, model)
  }
  guard before.owner == Some(owner) &&
    pending.owner == owner &&
    before.changes_generation == generation &&
    model.file_panel.changes_generation == generation &&
    before.changes
    is (ChangeListLoading(_) | ChangeListReady(refreshing=true, ..)) else {
    return (@cmd.none, model)
  }
  let model = { ..model, pending_review_context: None, }
  if error is Some(message) {
    return model.notify_notice(dispatch, ReviewLoadFailed(message))
  }
  open_loaded_review_context(dispatch, model, pending.selection)
}

///|
fn open_loaded_review_context(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  selection : @mention_context.ReviewChanges,
) -> (@cmd.Cmd, Model) {
  guard model.file_panel.changes
    is @fileeditor.ChangeListReady(files~, refreshing=false, ..) &&
    files.search_by(change => {
      change.path.0 == selection.source.file &&
      change.original_path.map(path => path.0) == selection.source.original_file
    })
    is Some(index) else {
    return model.notify_notice(dispatch, ReviewSelectionUnavailable)
  }
  let (command, opened) = open_changed_file(
    dispatch,
    model,
    files[index],
    navigation_last=None,
  )
  (
    command,
    {
      ..opened,
      right_panel_open: true,
      file_panel: opened.file_panel.with_review_context_reveal(selection),
    },
  )
}

///|
fn Model::accepts_editor_owner(
  self : Model,
  owner : @interop.ConversationIdentity,
  cloud_epoch : Int32?,
) -> Bool {
  let ctx = file_ctx(self)
  self.file_panel.owner == Some(owner) &&
  ctx.owner == owner &&
  ctx.cloud_files.map(files => files.epoch) == cloud_epoch
}

///|
fn editor_checkout_ready(ctx : @fileeditor.Ctx) -> Bool {
  ctx.root() is Some(_) &&
  (
    ctx.owner is @interop.Cloud(..) ||
    (ctx.placement is Some(value) && value.is_ready())
  )
}

///|
fn apply_review_context_change(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  owner : @interop.ConversationIdentity,
  selection : @mention_context.ReviewChanges,
  adding~ : Bool,
) -> (@cmd.Cmd, Model) {
  guard file_ctx(model).owner == owner &&
    model.file_panel.accepts_review_context(selection) else {
    return (@cmd.none, model)
  }
  if owner is @interop.Cloud(..) {
    guard model.composer_input().quote_target() is Some(identity) &&
      identity.owner == owner else {
      return (@cmd.none, model)
    }
    return (
      dispatch(
        ComposerReply({
          identity,
          content: @composer.ReviewChanges(selection, adding~),
          images: [],
          send: false,
          accepted: @cmd.none,
          declined: @cmd.none,
        }),
      ),
      model,
    )
  }
  guard model.active_conversation() is Some(conv) else {
    return (@cmd.none, model)
  }
  (
    @cmd.none,
    model.replace_conversation(
      conv.with_draft_mentions(draft => {
        draft.with_review_changes(selection, adding~)
      }),
    ),
  )
}

///|
fn apply_semantic_selection_change(
  model : Model,
  owner : @interop.ConversationKey,
  reference : @mention_context.SemanticSearchReference?,
) -> (@cmd.Cmd, Model) {
  guard model.active_conversation() is Some(conv) &&
    conv.device == owner.channel &&
    conv.session_id == owner.session else {
    return (@cmd.none, model)
  }
  (
    @cmd.none,
    model.replace_conversation(
      conv.with_draft_mentions(draft => draft.with_semantic_selection(reference)),
    ),
  )
}

///|
fn open_changed_file(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  change : @fileeditor.ChangedFile,
  navigation_last~ : Bool?,
) -> (@cmd.Cmd, Model) {
  let ctx = file_ctx(model)
  guard editor_checkout_ready(ctx) else { return (@cmd.none, model) }
  guard ctx.root().map(root => @resource.join_relative(root, change.path))
    is Some(resource) else {
    return (@cmd.none, model)
  }
  let model = model.begin_editor_navigation()
  let had_active = @dock.active_file(model.dock_state()) is Some(_)
  let dock = if model.dock_state().active is Some(FilePicker) {
    @dock.resolve_pick(model.dock_state(), File(path=resource))
  } else {
    @dock.open_file(model.dock_state(), resource)
  }
  let model = model.with_dock_state(dock)
  let (cmd, panel) = @fileeditor.open_changed_document(
    dispatch.map(msg => FileEditor(msg)),
    model.file_panel,
    file_ctx(model),
    change,
    had_active~,
  )
  let panel = match navigation_last {
    Some(last) =>
      panel.with_review_navigation_destination(file_ctx(model), change, last)
    None =>
      panel.with_review_navigation_destination(
        file_ctx(model),
        change,
        false,
        cross_file=false,
      )
  }
  (cmd, { ..model, file_panel: panel, })
}

///|
fn open_historical_file(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  diff : @dock.GitHistoryDiff,
) -> (@cmd.Cmd, Model) {
  let ctx = file_ctx(model)
  guard editor_checkout_ready(ctx) else { return (@cmd.none, model) }
  let model = model.begin_editor_navigation()
  let dock = @dock.open_history_diff(model.dock_state(), diff)
  let model = model.with_dock_state(dock)
  let (cmd, panel) = @fileeditor.open_history_diff(
    dispatch.map(msg => FileEditor(msg)),
    model.file_panel,
    file_ctx(model),
    diff,
  )
  (cmd, { ..model, file_panel: panel, })
}

///|
/// Single integration boundary between the root shell and `@fileeditor`.
fn update_file_editor(
  dispatch : @cmd.Emit[Msg],
  msg : @fileeditor.Msg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  if try_update_editor_feedback(dispatch, msg, model) is Some(result) {
    return result
  }
  if try_update_office_or_pdf(dispatch, msg, model) is Some(result) {
    return result
  }
  match msg {
    @fileeditor.ReviewContextRevealFinished(source~, found=false) => {
      guard model.file_panel.review_context_reveal is Some(selection) &&
        selection.source == source else {
        return (@cmd.none, model)
      }
      let (command, panel) = @fileeditor.update(
        dispatch.map(msg => FileEditor(msg)),
        msg,
        model.file_panel,
        file_ctx(model),
      )
      let (notice, next) = { ..model, file_panel: panel, }.notify_notice(
        dispatch,
        ReviewSelectionMismatch,
      )
      (@cmd.batch([command, notice]), next)
    }
    @fileeditor.ReviewContextChanged(owner~, selection~, adding~) =>
      apply_review_context_change(dispatch, model, owner, selection, adding~)
    @fileeditor.SemanticSelectionChanged(owner~, reference~) =>
      apply_semantic_selection_change(model, owner, reference)
    @fileeditor.SearchMatchSelected(path~, range~) =>
      match model.cloud_identity() {
        Some(owner) =>
          open_cloud_workspace_file(dispatch, model, owner, path, Some(range))
        None => request_open_workspace_path(dispatch, model, path, Some(range))
      }
    @fileeditor.FileSelected(path~, ..) =>
      if model.cloud_selected() {
        guard file_ctx(model).root() is Some(root) else {
          return (@cmd.none, model)
        }
        open_cloud_relative(dispatch, model, root, path, None)
      } else {
        request_open_workspace_path(dispatch, model, path.0, None)
      }
    @fileeditor.ChangedFileSelected(change) =>
      open_changed_file(dispatch, model, change, navigation_last=None)
    @fileeditor.ChangedFileNavigated(change, last) =>
      open_changed_file(dispatch, model, change, navigation_last=Some(last))
    @fileeditor.HistoricalFileSelected(diff) =>
      open_historical_file(dispatch, model, diff)
    @fileeditor.OpenNavigationLocation(owner~, path~, range~, cloud_epoch~) => {
      guard model.accepts_editor_owner(owner, cloud_epoch) else {
        return (@cmd.none, model)
      }
      match owner {
        Host(_) =>
          request_open_workspace_path(dispatch, model, path.path, Some(range))
        Cloud(..) => {
          let model = model.begin_editor_navigation()
          show_editor_resource(
            dispatch,
            model,
            path,
            Some(range),
            file_link_generation=model.file_panel.file_link_generation,
          )
        }
      }
    }
    @fileeditor.LanguageRequestFailed(owner~, message~, cloud_epoch~) => {
      guard model.accepts_editor_owner(owner, cloud_epoch) else {
        return (@cmd.none, model)
      }
      if model.notifications.any(toast => toast.message == FileFailure(message)) {
        (@cmd.none, model)
      } else {
        model.notify_file_error(dispatch, message)
      }
    }
    @fileeditor.GithubReview(CheckAvailability) =>
      update_msg(dispatch, Github(@github.RefreshCurrent), model)
    @fileeditor.GithubReview(Refresh) if !model.github.has_open_pr() =>
      update_msg(dispatch, Github(@github.RefreshCurrent), model)
    @fileeditor.UpdatePullRequest => {
      guard model.file_panel.github_review.review is Some(review) &&
        model.file_panel.github_review.checkout is Some(checkout) &&
        model.github.scope == Some(checkout) &&
        !model.file_panel.github_review.busy else {
        return (@cmd.none, model)
      }
      update_msg(dispatch, Github(@github.UpdatePullRequest(review.url)), model)
    }
    _ => delegate_file_editor_update(dispatch, msg, model)
  }
}

///|
fn Model::owner_idle(
  self : Model,
  owner : @interop.ConversationIdentity,
) -> Bool {
  match owner {
    @interop.Cloud(account~, session~) =>
      self.cloud.user_id == Some(account) &&
      !self.cloud.conversations.get(session).map_or(false, c => c.generating)
    @interop.Host(key) =>
      self
      .find_conversation(key.channel, key.session)
      .map_or(true, c => c.run is NoRun(..))
  }
}

///|
fn delegate_file_editor_update(
  dispatch : @cmd.Emit[Msg],
  msg : @fileeditor.Msg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  if msg is @fileeditor.PdfCloudWrite(..) {
    guard model.account is Some(auth) &&
      model.cloud.user_id == Some(auth.user.user_id) else {
      return (@cmd.none, model)
    }
    return (
      model.file_panel.cloud_pdf_write(
        dispatch.map(next => FileEditor(next)),
        msg,
        auth.user.user_id,
        auth.token,
      ),
      model,
    )
  }
  if msg
    is (@fileeditor.FileDownloadReady(owner~, auth_epoch~, ..)
    | @fileeditor.FileDownloaded(owner~, auth_epoch~, ..)) {
    guard owner is @interop.Cloud(account~, ..) &&
      model.cloud.epoch == auth_epoch &&
      model.account is Some(credentials) &&
      credentials.user.user_id == account else {
      return (@cmd.none, model)
    }
  }
  if msg
    is @fileeditor.FileDownloadReady(
      owner~,
      auth_epoch~,
      generation~,
      path~,
      bytes~,
    ) {
    return (
      @fileeditor.browser_download(
        dispatch.map(next => FileEditor(next)),
        owner,
        auth_epoch,
        generation,
        path,
        bytes,
      ),
      model,
    )
  }
  let preview = if msg is @fileeditor.StatsLoaded(owner~, epoch~, stats~, ..) &&
    model.file_panel.owner == Some(owner) &&
    model.file_panel.request_epoch == epoch {
    let mut preview = model.preview
    for stat in stats {
      preview = preview.observe_file(stat.path, stat.signature)
    }
    preview
  } else {
    model.preview
  }
  let before = model.file_panel
  let model = if physical_equal(preview, model.preview) {
    model
  } else {
    { ..model, preview, }
  }
  let ctx = file_ctx(model)
  let (cmd, panel) = @fileeditor.update(
    dispatch.map(msg => FileEditor(msg)),
    msg,
    before,
    ctx,
  )
  let (panel, pdf_edits) = panel.take_pdf_manual_edits()
  let mut model = model
  for (owner, edit) in pdf_edits {
    match owner {
      Host(key) =>
        if model.find_conversation(key.channel, key.session) is Some(conv) {
          model = model.replace_conversation({
            ..conv,
            pdf_manual_edits: @mention_context.compose_pdf_manual_edit(
              conv.pdf_manual_edits,
              edit,
            ),
          })
        }
      Cloud(account~, session~) =>
        if model.cloud.user_id == Some(account) &&
          model.cloud.conversations.get(session) is Some(conv) {
          model = {
            ..model,
            cloud: model.cloud.replace(session, {
              ..conv,
              pdf_manual_edits: @mention_context.compose_pdf_manual_edit(
                conv.pdf_manual_edits,
                edit,
              ),
            }),
          }
        }
    }
  }
  if msg is @fileeditor.FileWatchFailed(message~, ..) {
    let next = { ..model, file_panel: panel, }
    if panel.watch_error is Some(err) &&
      err == message &&
      before.watch_error != Some(message) &&
      !model.notifications.any(toast => toast.message == FileFailure(message)) {
      let (toast, next) = next.notify_file_error(dispatch, message)
      return (@cmd.batch([cmd, toast]), next)
    }
    return (cmd, next)
  }
  if msg is @fileeditor.FileDownloaded(result=Err(message), ..) {
    let (notice, next) = { ..model, file_panel: panel, }.notify_file_error(
      dispatch, message,
    )
    return (@cmd.batch([cmd, notice]), next)
  }
  if msg
    is (@fileeditor.PdfTextLinesLoaded(..)
    | @fileeditor.PdfTextEditFinished(..)) &&
    panel.error is Some(message) &&
    before.error != Some(message) {
    let (notice, next) = { ..model, file_panel: panel, }.notify_file_error(
      dispatch, message,
    )
    return (@cmd.batch([cmd, notice]), next)
  }
  let github = if msg
    is @fileeditor.GithubReview(Loaded(epoch, Ok(ReviewLoaded(review)), _)) &&
    epoch == before.github_review.epoch &&
    review.map(pr => pr.url) != model.github.current_url() {
    model.github.invalidate_current()
  } else {
    model.github
  }
  let next = if physical_equal(panel, model.file_panel) &&
    physical_equal(github, model.github) {
    model
  } else {
    { ..model, file_panel: panel, github, }
  }
  let next = match msg {
    @fileeditor.WorkspaceInvalidated(
      owner=@interop.Cloud(account~, ..) as owner,
      auth_epoch~,
    ) if before.owner == Some(owner) &&
      owner == ctx.owner &&
      ctx.cloud_files.map(files => files.epoch) == Some(auth_epoch) &&
      model.cloud.user_id == Some(account) &&
      model.cloud.epoch == auth_epoch &&
      model.owner_idle(owner) => next.bump_excerpt_revision(owner)
    @fileeditor.FsChanged(root~, generation~, changes=Some(items)) if !items.is_empty() &&
      before.owner == Some(ctx.owner) &&
      before.accepts_watch(ctx, root, generation) &&
      model.owner_idle(ctx.owner) => next.bump_excerpt_revision(ctx.owner)
    _ => next
  }
  let (reveal_cmd, next) = finish_review_context_load(
    dispatch, msg, before, next,
  )
  if model.github.review_pending &&
    msg is @fileeditor.ChangesLoaded(owner~, generation~, files~, ..) &&
    before.owner == Some(owner) &&
    before.changes_generation == generation &&
    panel.changes_generation == generation &&
    panel.changes is ChangeListReady(refreshing=false, ..) {
    let next = { ..next, github: { ..next.github, review_pending: false, }, }
    if next.dock_state().active is Some(FilePicker) &&
      next.file_panel.explorer_mode is ExplorerChanges &&
      files
      .iter()
      .filter(file => {
        !(file.kind is (ChangeUntracked | ChangeSubmodule | ChangeSymlink))
      })
      .next()
      is Some(change) {
      let (open_cmd, next) = open_changed_file(
        dispatch,
        next,
        change,
        navigation_last=None,
      )
      return (@cmd.batch([cmd, reveal_cmd, open_cmd]), next)
    }
    (@cmd.batch([cmd, reveal_cmd]), next)
  } else {
    let combined = if physical_equal(reveal_cmd, @cmd.none) {
      cmd
    } else if physical_equal(cmd, @cmd.none) {
      reveal_cmd
    } else {
      @cmd.batch([cmd, reveal_cmd])
    }
    (combined, next)
  }
}
