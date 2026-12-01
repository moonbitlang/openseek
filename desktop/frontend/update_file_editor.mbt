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
  // Opening Changes starts (or joins) its normal owner/generation-fenced
  // inventory load. Keep the target separately until the authoritative reply
  // arrives; the viewer's reveal state requires an already-open document.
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
  // A coalesced refresh is still loading. Stale/duplicate replies cannot
  // complete a newer jump, and an intermediate empty list is not deletion.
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
/// Check whether a panel callback stamped with `owner` and `cloud_epoch` still
/// targets the live file panel.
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
  if model.screen is Codex {
    return (
      @cmd.none,
      { ..model, codex: model.codex.with_review_changes(selection, adding~), },
    )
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
  let draft : @composer.Draft = {
    task: conv.task,
    mentions: conv.mentions,
    images: conv.images,
  }
  (
    @cmd.none,
    model.replace_conversation({
      ..conv,
      mentions: draft.with_review_changes(selection, adding~).mentions,
    }),
  )
}

///|
fn apply_semantic_selection_change(
  model : Model,
  owner : @interop.ConversationKey,
  reference : @mention_context.SemanticSearchReference?,
) -> (@cmd.Cmd, Model) {
  // Codex owns a separate composer state from OpenSeek. The file editor
  // still emits one shared selection event, so route it to the selected
  // Codex task before looking for an OpenSeek conversation. The exact
  // owner fence prevents a delayed selection from retargeting a newly
  // selected task or a different device.
  if model.screen is Codex {
    guard owner.channel == model.focused &&
      model.codex.active_id() is Some(session) &&
      session == owner.session else {
      return (@cmd.none, model)
    }
    return (
      @cmd.none,
      { ..model, codex: model.codex.with_semantic_selection(reference), },
    )
  }
  guard model.active_conversation() is Some(conv) &&
    conv.device == owner.channel &&
    conv.session_id == owner.session else {
    return (@cmd.none, model)
  }
  let draft : @composer.Draft = {
    task: conv.task,
    mentions: conv.mentions,
    images: [],
  }
  (
    @cmd.none,
    model.replace_conversation({
      ..conv,
      mentions: draft.with_semantic_selection(reference).mentions,
    }),
  )
}

///|
/// A Changes row is the review action: open/activate the same ordinary file
/// tab, then let the file subsystem pair its working-tree document with the
/// row's HEAD path. Deleted rows have no working file but still use the
/// current path as their tab identity.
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
/// Historical rows open immutable commit/path identities rather than joining
/// the ordinary filesystem tab projection.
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
///
/// Cross-domain intents (composer annotations, Office/PDF capture, dock tab
/// opening, language/watcher failure toasts, GitHub review, cloud downloads)
/// are routed here; everything else flows through one `@fileeditor.update`
/// delegation followed by post-update observations.
fn update_file_editor(
  dispatch : @cmd.Emit[Msg],
  msg : @fileeditor.Msg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  match msg {
    @fileeditor.EditorCommentAdded(..)
    | @fileeditor.DiffCommentAdded(..)
    | @fileeditor.ApplyAllFeedback
    | @fileeditor.ApplyEditorFeedback(_) =>
      update_editor_feedback(dispatch, msg, model)
    @fileeditor.OfficeSelectionChanged(..)
    | @fileeditor.PdfSelectionChanged(..)
    | @fileeditor.OfficeSelectionConfirmed(_)
    | @fileeditor.OfficeFeedbackSubmitted(_, _, ..)
    | @fileeditor.OfficeRegionRequested
    | @fileeditor.OfficeRegionFinished(_, _)
    | @fileeditor.OfficeRegionSubmissionDeclined(_)
    | @fileeditor.PdfCaptureRequested
    | @fileeditor.PdfCaptureFinished(..)
    | @fileeditor.PdfCaptureSubmissionDeclined(_) =>
      update_office_or_pdf_editor_msg(dispatch, msg, model)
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
    // Search rows use the same ordinary positioned-open path as definition,
    // mention, and Quick Open navigation. An active picker is fulfilled in
    // place; an already-open file is activated.
    @fileeditor.SearchMatchSelected(path~, range~) =>
      match model.cloud_identity() {
        Some(owner) =>
          open_cloud_file(dispatch, model, owner, path, Some(range))
        None => request_open_path(dispatch, model, path, Some(range))
      }
    // The host classifies tree selections before the dock opens their viewer.
    @fileeditor.FileSelected(path~, ..) =>
      if model.cloud_selected() {
        guard file_ctx(model).root() is Some(root) else {
          return (@cmd.none, model)
        }
        open_cloud_relative(dispatch, model, root, path, None)
      } else {
        request_open_path(dispatch, model, path.0, None)
      }
    @fileeditor.ChangedFileSelected(change) =>
      open_changed_file(dispatch, model, change, navigation_last=None)
    @fileeditor.ChangedFileNavigated(change, last) =>
      open_changed_file(dispatch, model, change, navigation_last=Some(last))
    @fileeditor.HistoricalFileSelected(diff) =>
      open_historical_file(dispatch, model, diff)
    // Definition/reference jumps share file routing. Their original owner
    // stamp rejects a language reply that outlived a conversation switch.
    @fileeditor.OpenNavigationLocation(owner~, path~, range~, cloud_epoch~) => {
      guard model.accepts_editor_owner(owner, cloud_epoch) else {
        return (@cmd.none, model)
      }
      match owner {
        Host(_) => request_open_path(dispatch, model, path.path, Some(range))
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
    // Definition/References providers live inside the imperative Viewer, but
    // their host failures belong on the app's ordinary toast rail. Fence the
    // callback by its original conversation and coalesce identical live
    // toasts: one user gesture can cause Viewer to ask more than once.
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
fn delegate_file_editor_update(
  dispatch : @cmd.Emit[Msg],
  msg : @fileeditor.Msg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  // Download handoffs and errors belong to the account, even after
  // navigation leaves the initiating file panel.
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
  let model = { ..model, preview, }
  let (cmd, panel) = @fileeditor.update(
    dispatch.map(msg => FileEditor(msg)),
    msg,
    before,
    file_ctx(model),
  )
  // Keep watcher lifecycle state in the file-editor package, but present an
  // accepted current-generation failure on the app-owned toast rail.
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
  // The host can discover a closed/replaced PR while loading comments.
  // Feed that observation back through the one discovery owner. A retired
  // comment request must never invalidate a newer checkout's status.
  let github = if msg
    is @fileeditor.GithubReview(Loaded(epoch, Ok(ReviewLoaded(review)), _)) &&
    epoch == before.github_review.epoch &&
    review.map(pr => pr.url) != model.github.current_url() {
    model.github.invalidate_current()
  } else {
    model.github
  }
  let next = { ..model, file_panel: panel, github, }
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
    // Only the Review navigation initiated by checkout may open a file.
    // A newer user selection wins while the snapshot is being fetched.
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
    (@cmd.batch([cmd, reveal_cmd]), next)
  }
}
