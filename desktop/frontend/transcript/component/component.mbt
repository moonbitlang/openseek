///|
/// Which conversation source supplied the normalized rows. The component uses
/// this for source-specific transcript labels and renderer identity.
#derive(Eq)
pub(all) enum Source {
  OpenSeek
}

///|
pub fn Source::wire(self : Source) -> String {
  match self {
    OpenSeek => "openseek"
  }
}

///|
/// One visible transcript item paired with the stable identity used by keyed
/// reconciliation. The identity is opaque to the component's callers and is
/// never emitted as a DOM id or attribute.
#derive(Eq)
pub(all) struct VisibleRow {
  item : @transcript.TranscriptItem
  identity : String
  // Explicit producer turn, when messages from overlapping turns can coexist.
  turn : String?
  streaming : Bool
}

///|
/// Key transcript snapshots that supply no row identities of their own.
pub fn VisibleRow::history(
  items : Array[@transcript.TranscriptItem],
) -> Array[VisibleRow] {
  let rows : Array[VisibleRow] = []
  for index, item in items {
    let identity = match item.sequence {
      Some(sequence) => "s\{sequence}"
      None => "l\{index}"
    }
    rows.push({ item, identity, turn: None, streaming: false, })
  }
  rows
}

///|
/// One registered project offered by the empty transcript's project switcher.
/// The resource keeps its device identity while `label` is the compact final
/// path component shown in the title and menu.
#derive(Eq)
pub(all) struct ProjectChoice {
  root : @common.Uri
  label : String
}

///|
/// The conversation data rendered by the component. The application computes
/// durable chronology and active-run ownership; this package owns only the
/// transcript subtree and its scroll behavior.
#derive(Eq)
struct Input {
  locale : @i18n.Locale
  dark_mode : Bool
  font_size : Int32
  minimal : Bool
  source : Source
  focused : @interop.ChannelId?
  cloud_account : String?
  cloud_access : @cloud_client.Access?
  active_session : String
  archived : Bool
  can_fork : Bool
  // Disable every conversation while a request is pending; only its source
  // answer receives the spinner's terminal sequence below.
  fork_busy : Bool
  edit_busy : Bool
  forking : Int32?
  editable_users : Array[Int32]
  identity : String
  // Where the reader left this conversation last time, read once by `init`.
  scroll : ScrollPosition
  older_history : Bool
  loading_older_history : Bool
  // The registered project that owns this conversation, kept separate from
  // `root`: a managed worktree resolves files from its checkout while the
  // empty-state question should still name the project the user selected.
  project_label : String?
  // The registered project behind `project_label`. Kept separate from `root`,
  // which may be a managed worktree checkout instead of the main project.
  current_project : @common.Uri?
  // Every registered project on the focused device, in sidebar order.
  projects : Array[ProjectChoice]
  // Only an unsent, unpersisted draft may change its project here.
  can_choose_project : Bool
  // Root-owned menu state participates in the shell's native-view occlusion.
  project_menu_open : Bool
  project_query : String
  // The concrete project or worktree root sent alongside relative Markdown
  // image paths so the owning host, rather than the frontend, resolves them.
  root : @common.Uri?
  items : Array[VisibleRow]
  // Only the live tail renders this snapshot; it is never a history row.
  run : @transcript.RunHeartbeat?
  // The in-flight assistant text to show below the committed rows, or `None`
  // when nothing is streaming. It is deliberately not a `VisibleRow`: the
  // rows are the durable record and this is not durable yet.
  streaming_response : String?
  // Live reasoning is likewise provisional. It is plain text until complete;
  // the durable response replaces it and renders Markdown once.
  streaming_reasoning : String?
  reasoning_complete : Bool
  streaming_identity : String
  excerpt_revision : Int32
}

///|
pub fn Input::Input(
  locale~ : @i18n.Locale = English,
  dark_mode~ : Bool = false,
  font_size~ : Int32 = ARTIFACT_DEFAULT_FONT_SIZE,
  minimal~ : Bool = false,
  source~ : Source,
  focused? : @interop.ChannelId,
  cloud_account? : String,
  cloud_access? : @cloud_client.Access,
  identity? : String,
  active_session~ : String,
  archived~ : Bool = false,
  can_fork~ : Bool = false,
  fork_busy~ : Bool = false,
  edit_busy~ : Bool = false,
  forking? : Int32,
  editable_users~ : Array[Int32] = [],
  scroll~ : ScrollPosition = Pinned,
  older_history~ : Bool = false,
  loading_older_history~ : Bool = false,
  project_label? : String,
  current_project~ : @common.Uri?,
  projects~ : Array[ProjectChoice],
  can_choose_project~ : Bool,
  project_menu_open~ : Bool,
  project_query~ : String,
  root~ : @common.Uri?,
  items~ : Array[VisibleRow],
  run? : @transcript.RunHeartbeat,
  streaming_response~ : String?,
  streaming_reasoning? : String,
  reasoning_complete~ : Bool = false,
  streaming_identity~ : String,
  excerpt_revision~ : Int32 = 0,
) -> Input {
  {
    locale,
    dark_mode,
    font_size,
    minimal,
    source,
    focused,
    cloud_account,
    cloud_access,
    active_session,
    archived,
    can_fork,
    fork_busy,
    edit_busy,
    forking,
    editable_users,
    identity: identity.unwrap_or(active_session),
    scroll,
    older_history,
    loading_older_history,
    project_label,
    current_project,
    projects,
    can_choose_project,
    project_menu_open,
    project_query,
    root,
    items,
    run,
    streaming_response,
    streaming_reasoning,
    reasoning_complete,
    streaming_identity,
    excerpt_revision,
  }
}

///|
/// Parent-owned actions used by links in the transcript. They are captured by
/// the component construction and never stored in its Model.
pub(all) struct Actions {
  open : @cmd.Emit[String]
  jump : @cmd.Emit[@mention_context.Target]
  open_review_changes : @cmd.Emit[@mention_context.ReviewChanges]
  show_review_changes : @cmd.Emit[Array[@mention_context.ReviewChanges]]
  artifact_context : @cmd.Emit[ArtifactInteraction]
  cloud_unauthorized : @cmd.Emit[@cloud_client.Access]
  /// Open another session's transcript. Used by a sub-run tool card to reach
  /// the child transcript it names.
  open_session : @cmd.Emit[String]
  fork : @cmd.Emit[Int32]
  edit_user : @cmd.Emit[(Int32, @composer.Draft)]
  /// Start a fresh draft in another registered project.
  choose_project : @cmd.Emit[@common.Uri]
  /// Open the shell-owned folder picker to register another project.
  new_project : @cmd.Cmd
  toggle_project_menu : @cmd.Cmd
  dismiss_project_menu : @cmd.Cmd
  project_query_changed : @cmd.Emit[String]
  /// Where the reader was when this conversation left the screen. The root
  /// keeps it per conversation and hands it back through `Input::scroll`.
  departed : @cmd.Emit[ScrollPosition]
  load_older : @cmd.Cmd
}

///|
/// Scroll ownership and overview state for one mounted conversation. The
/// component lives exactly as long as its conversation is on screen (the
/// root keys it by conversation), so `init` alone decides where a fresh
/// component starts: at the tail, or where the reader left this conversation.
#derive(Eq)
priv struct Model {
  pinned : Bool
  overview : @transcript_overview.State
  image_owner : ImageOwner
  images : ImageCache
  artifact_owner : ArtifactOwner
  artifact_files : ArtifactFileCache
  next_artifact_request_id : Int32
  excerpt_store : ExcerptStore
  next_excerpt_request_id : Int32
  excerpt_revision : Int32
}

///|
priv enum Msg {
  Pinned(Bool)
  JumpToLatest
  NativeJumpToLatest(NativeJump, String, (@mobile_shell.Outcome) -> Unit)
  ContentRendered
  ImageRequested(String)
  ImageResolved(ImageOwner, String, ImageReadResult)
  ArtifactRequested(String)
  ArtifactRetryRequested(String)
  ArtifactResolved(ArtifactOwner, Int32, String, ArtifactReadResult)
  ExcerptVisible(String)
  ExcerptRevisionChanged
  ExcerptRetryRequested(String)
  ExcerptResolved(ArtifactOwner, Int32, String, ArtifactReadResult)
  ExcerptExtracted(
    ArtifactOwner,
    Int32,
    String,
    Result[@file_excerpt.ExcerptContent, String],
  )
  Overview(@transcript_overview.Msg)
}

///|
fn artifact_host_context(input : Input) -> ArtifactHostContext {
  {
    theme: artifact_theme(input.dark_mode),
    locale: input.locale,
    font_size: input.font_size,
  }
}

///|
fn resolve_artifact_host_context(
  cell : Ref[ArtifactHostContext?]?,
  fallback : ArtifactHostContext,
) -> ArtifactHostContext {
  match cell {
    Some(cell) => cell.val.unwrap_or(fallback)
    None => fallback
  }
}

///|
fn Model::update(
  self : Model,
  input : Input,
  msg : Msg,
  emit : @cmd.Emit[Msg],
  mounted~ : () -> Bool = () => true,
  cloud_unauthorized~ : @cmd.Emit[@cloud_client.Access] = @cmd.Emit(_ => {
    @cmd.none
  }),
  artifact_fetches? : ArtifactFetchScope,
  excerpt_fetches? : ArtifactFetchScope,
  excerpt_specs? : Map[String, @workspace_file_ref.FileExcerptRef],
  artifact_context? : Ref[ArtifactHostContext?],
) -> (Model, @cmd.Cmd) {
  // The conversation is fixed for this component's lifetime, but its image
  // root can move (a worktree gets bound after the first send). Never project
  // the previous root's data URLs into a render for the new one.
  let image_owner = input.image_owner()
  let artifact_owner = input.artifact_owner()
  // Read the latest host context at `after_render` execution time rather than
  // capturing `input` at `update` time: a theme, locale, or font-size change
  // arriving before the next frame updates `synced_artifact_context` during
  // `view4` before `after_render` callbacks drain, so a captured snapshot would
  // overwrite the fresh context back to the pre-change values.
  let fallback_artifact_context = artifact_host_context(input)
  let current_artifact_context = () => {
    resolve_artifact_host_context(artifact_context, fallback_artifact_context)
  }
  let (self, invalidation_cmd) = if self.artifact_owner != artifact_owner {
    if artifact_fetches is Some(scope) {
      scope.abort_all()
    }
    if excerpt_fetches is Some(scope) {
      scope.abort_all()
    }
    (
      {
        ..self,
        artifact_owner,
        artifact_files: ArtifactFileCache::empty(),
        excerpt_store: ExcerptStore::empty(),
        excerpt_revision: input.excerpt_revision,
      },
      @cmd.none,
    )
  } else if self.excerpt_revision != input.excerpt_revision {
    let (excerpt_store, cmd, next_excerpt_request_id) = self.excerpt_store.invalidate(
      artifact_owner,
      input.cloud_access,
      self.next_excerpt_request_id,
      emit,
      fetches?=excerpt_fetches,
    )
    (
      {
        ..self,
        excerpt_store,
        next_excerpt_request_id,
        excerpt_revision: input.excerpt_revision,
      },
      cmd,
    )
  } else {
    (self, @cmd.none)
  }
  let self = if self.image_owner == image_owner {
    self
  } else {
    { ..self, image_owner, images: ImageCache::empty(), }
  }
  let (next, msg_cmd) = self.apply_msg(
    input,
    msg,
    emit,
    image_owner~,
    artifact_owner~,
    current_artifact_context~,
    mounted~,
    cloud_unauthorized~,
    artifact_fetches?,
    excerpt_fetches?,
    excerpt_specs?,
  )
  (next, @cmd.batch([invalidation_cmd, msg_cmd]))
}

///|
fn Model::apply_msg(
  self : Model,
  input : Input,
  msg : Msg,
  emit : @cmd.Emit[Msg],
  image_owner~ : ImageOwner,
  artifact_owner~ : ArtifactOwner,
  current_artifact_context~ : () -> ArtifactHostContext,
  mounted~ : () -> Bool,
  cloud_unauthorized~ : @cmd.Emit[@cloud_client.Access],
  artifact_fetches? : ArtifactFetchScope,
  excerpt_fetches? : ArtifactFetchScope,
  excerpt_specs? : Map[String, @workspace_file_ref.FileExcerptRef],
) -> (Model, @cmd.Cmd) {
  match msg {
    Pinned(pinned) => ({ ..self, pinned, }, @cmd.none)
    NativeJumpToLatest(owner, token, finish) => {
      guard !self.pinned &&
        owner.mounted &&
        owner.action is Some(action) &&
        action.token == token &&
        @mobile_shell.allows(Transcript) else {
        return (self, @cmd.custom_cmd(_ => finish(Rejected)))
      }
      (
        { ..self, pinned: true, },
        @cmd.batch([
          scroll_after_render(
            mounted=() => mounted() && @mobile_shell.allows(Transcript),
            finish=ok => finish(if ok { Completed } else { Rejected }),
          ),
          report_visible_turn_after_render(emit, current=self.overview.active),
        ]),
      )
    }
    JumpToLatest =>
      (
        { ..self, pinned: true, },
        @cmd.batch([
          scroll_after_render(mounted~),
          report_visible_turn_after_render(emit, current=self.overview.active),
        ]),
      )
    ContentRendered => {
      // Rendered content grew or changed size. A pinned reader follows the
      // tail; the overview re-reads which turn sits under the reading line.
      let commands : Array[@cmd.Cmd] = []
      if self.pinned {
        commands.push(scroll_after_render())
      }
      commands.push(
        report_visible_turn_after_render(
          emit,
          current=self.overview.active,
          unpinned=!self.pinned,
        ),
      )
      commands.push(self.images.apply_after_render())
      commands.push(discover_artifact_files(emit))
      commands.push(
        self.artifact_files.apply_after_render(
          artifact_owner,
          context=current_artifact_context,
        ),
      )
      (self, @cmd.batch(commands))
    }
    ImageRequested(path) => {
      let (images, command) = self.images.begin_read(image_owner, path, emit)
      ({ ..self, images, }, @cmd.batch([command, images.apply_after_render()]))
    }
    ImageResolved(owner, path, result) => {
      guard owner == image_owner else { return (self, @cmd.none) }
      let images = self.images.settle(path, result)
      ({ ..self, images, }, images.apply_after_render())
    }
    ArtifactRequested(reference) => {
      let request_id = self.next_artifact_request_id
      let (artifact_files, command, started) = self.artifact_files.begin_read(
        artifact_owner,
        input.cloud_access,
        reference,
        request_id,
        emit,
        fetches?=artifact_fetches,
      )
      (
        {
          ..self,
          artifact_files,
          next_artifact_request_id: if started {
            request_id + 1
          } else {
            request_id
          },
        },
        @cmd.batch([
          command,
          artifact_files.apply_after_render(
            artifact_owner,
            context=current_artifact_context,
          ),
        ]),
      )
    }
    ArtifactRetryRequested(reference) => {
      let request_id = self.next_artifact_request_id
      let (artifact_files, command, started) = self.artifact_files.retry_read(
        artifact_owner,
        input.cloud_access,
        reference,
        request_id,
        emit,
        fetches?=artifact_fetches,
      )
      (
        {
          ..self,
          artifact_files,
          next_artifact_request_id: if started {
            request_id + 1
          } else {
            request_id
          },
        },
        @cmd.batch([
          command,
          artifact_files.apply_after_render(
            artifact_owner,
            context=current_artifact_context,
          ),
        ]),
      )
    }
    ArtifactResolved(owner, request_id, reference, result) => {
      guard owner == artifact_owner else { return (self, @cmd.none) }
      let (artifact_files, unauthorized) = self.artifact_files.settle(
        reference, request_id, result,
      )
      let commands : Array[@cmd.Cmd] = [
        artifact_files.apply_after_render(
          artifact_owner,
          context=current_artifact_context,
        ),
      ]
      if unauthorized is Some(access) {
        commands.push(cloud_unauthorized(access))
      }
      ({ ..self, artifact_files, }, @cmd.batch(commands))
    }
    ExcerptVisible(spec_key) => {
      guard excerpt_specs.bind(specs => specs.get(spec_key)) is Some(excerpt) else {
        return (self, @cmd.none)
      }
      let request_id = self.next_excerpt_request_id
      let (excerpt_store, command, started) = self.excerpt_store.observe(
        artifact_owner,
        input.cloud_access,
        spec_key,
        excerpt,
        request_id,
        emit,
        fetches?=excerpt_fetches,
      )
      (
        {
          ..self,
          excerpt_store,
          next_excerpt_request_id: if started {
            request_id + 1
          } else {
            request_id
          },
        },
        command,
      )
    }
    ExcerptRevisionChanged => (self, @cmd.none)
    ExcerptRetryRequested(reference) => {
      let request_id = self.next_excerpt_request_id
      let (excerpt_store, command, started) = self.excerpt_store.retry_read(
        artifact_owner,
        input.cloud_access,
        reference,
        request_id,
        emit,
        fetches?=excerpt_fetches,
      )
      (
        {
          ..self,
          excerpt_store,
          next_excerpt_request_id: if started {
            request_id + 1
          } else {
            request_id
          },
        },
        command,
      )
    }
    ExcerptResolved(owner, request_id, reference, result) => {
      guard owner == artifact_owner else { return (self, @cmd.none) }
      let (excerpt_store, extract_cmd, next_excerpt_request_id, unauthorized) = self.excerpt_store.settle(
        artifact_owner,
        reference,
        request_id,
        self.next_excerpt_request_id,
        result,
        emit,
      )
      let commands : Array[@cmd.Cmd] = [extract_cmd]
      if unauthorized is Some(access) {
        commands.push(cloud_unauthorized(access))
      }
      (
        { ..self, excerpt_store, next_excerpt_request_id, },
        @cmd.batch(commands),
      )
    }
    ExcerptExtracted(owner, extract_id, spec_key, result) => {
      guard owner == artifact_owner else { return (self, @cmd.none) }
      (
        {
          ..self,
          excerpt_store: self.excerpt_store.settle_extracted(
            extract_id, spec_key, result,
          ),
        },
        @cmd.none,
      )
    }
    Overview(msg) => {
      let previous_active = self.overview.active
      let next = {
        ..self,
        overview: @transcript_overview.update(msg, self.overview),
      }
      match msg {
        // The clicked tick is already under the pointer. Revealing it could
        // move the rail beneath the pointer and transfer hover to a neighbor.
        Clicked(key) =>
          ({ ..next, pinned: false, }, scroll_turn_into_view(emit, key))
        // A transcript scroll may activate a tick outside the rail's visible
        // window. Reveal only an actual active-turn change so rail scrolling
        // itself cannot feed back into another write.
        ActiveChanged(_) =>
          if next.overview.active is None ||
            next.overview.active == previous_active {
            (next, @cmd.none)
          } else {
            (next, reveal_active_overview_tick())
          }
        _ => (next, @cmd.none)
      }
    }
  }
}

///|
/// Build the transcript state and return its independently updating Html.
///
/// Create one component per conversation on screen and dispose it when that
/// conversation leaves the screen (`Val::switch_by` keyed by conversation at
/// the root). Conversation identity therefore never changes inside a
/// component: `init` places the fresh scroller where the reader left this
/// conversation (or at its tail) and reports the first visible turn once its
/// DOM exists.
pub fn component(
  input : @rabbita.Val[Input],
  actions : Actions,
  native_jump? : (Json) -> Unit,
) -> @rabbita.Val[@html.Html] {
  let localization = @localization.Localization()
  let artifact_fetches = ArtifactFetchScope::new()
  let excerpt_fetches = ArtifactFetchScope::new()
  let excerpt_specs : Map[String, @workspace_file_ref.FileExcerptRef] = Map([])
  let synced_artifact_context : Ref[ArtifactHostContext?] = Ref(None)
  let jump = native_jump.map(publish => {
    (
      { publish, action: None, label: None, exposed: false, mounted: true, } :
      NativeJump)
  })
  let mounted = () => jump.map_or(true, binding => binding.mounted)
  let (state, emit) = @rabbita.create_state_with_input(
    input~,
    init=(emit, input) => {
      (
        {
          pinned: input.scroll is Pinned,
          overview: @transcript_overview.State::empty(),
          image_owner: input.image_owner(),
          images: ImageCache::empty(),
          artifact_owner: input.artifact_owner(),
          artifact_files: ArtifactFileCache::empty(),
          next_artifact_request_id: 1,
          excerpt_store: ExcerptStore::empty(),
          next_excerpt_request_id: 1,
          excerpt_revision: input.excerpt_revision,
        },
        @cmd.batch([
          match input.scroll {
            Pinned => scroll_after_render()
            Unpinned(anchor) => restore_scroll_after_render(anchor)
          },
          report_visible_turn_after_render(emit, current=None),
        ]),
      )
    },
    update=(state, input, msg, emit) => {
      state.update(
        input,
        msg,
        emit,
        mounted~,
        cloud_unauthorized=actions.cloud_unauthorized,
        artifact_fetches~,
        excerpt_fetches~,
        excerpt_specs~,
        artifact_context=synced_artifact_context,
      )
    },
    subscriptions=(model, input, emit) => {
      let scroll = transcript_subscription(
        model,
        emit,
        actions.departed,
        actions.artifact_context,
        if input.older_history {
          Some(actions.load_older)
        } else {
          None
        },
        localization,
        artifact_fetches,
        excerpt_fetches,
      )
      match jump {
        Some(binding) => @sub.batch([scroll, binding.subscription(emit)])
        None => scroll
      }
    },
  )
  // Every stream child renders in its own branch, keyed by the block within
  // its stream. A streaming delta then recomputes only the live block's Html;
  // each settled row keeps the Html it already has.
  //
  // Keeping the Html is not enough on its own: Rabbita's diff still walks a
  // node's subtree whenever the node is reached, so a delta would still cost
  // a comparison of every settled row's DOM. Each branch therefore wraps its
  // Html in `memo_by`, keyed by how many times the branch has rendered. The
  // branch renders only when its block changes (blocks compare by value), so
  // an unchanged key means an unchanged subtree, and the diff skips it. Stream
  // children are keyed, so a counter never meets another branch's counter.
  let blocks = input.map(input => {
    stream_blocks(input).map(block => (input.locale, block))
  })
  let (editors, edit_emit) = message_editor_states(
    blocks,
    actions,
    unpin=emit(Pinned(false)),
  )
  let rows = blocks.map2(editors, (blocks, editors) => {
    blocks.map(pair => (pair.0, pair.1, editors.for_block(pair.1)))
  })
  let rows = rows.map2(input.map(input => input.artifact_owner()), (rows, owner) => {
    rows.map(row => (row.0, row.1, row.2, owner))
  })
  let clock = run_clock(input)
  let excerpt_state = state.map(s => (Some(s.artifact_owner), s.excerpt_store))
  let retry_excerpt = emit.map(path => ExcerptRetryRequested(path))
  let rendered = rows.assoc_by(
    (key, row) => {
      let renders = Ref(0)
      let (changes, changes_emit) = message_changes_state(
        row.map(row => row.1),
        actions,
      )
      let editor_emit = edit_emit.map(msg => (key, msg))
      let (markdown, markdown_emit) = @rabbita.create_state(false, update=(
        previewing,
        _,
        _,
      ) => (!previewing, @cmd.none))
      let block_clock = row
        .map(row => row.1.has_live_minimal_process())
        .switch_by(by=live => if live { "live" } else { "static" }, live => {
          if live {
            clock
          } else {
            @rabbita.Val::constant(0.0)
          }
        })
      let block_excerpts = row
        .map(row => row.1.has_file_excerpts())
        .switch_by(by=has => if has { "excerpts" } else { "none" }, has => {
          if has {
            excerpt_state
          } else {
            @rabbita.Val::constant((None, ExcerptStore::empty()))
          }
        })
      let content = changes
        .map3(row, markdown, (changes, row, previewing) => {
          (changes, row, previewing)
        })
        .map2(block_excerpts, (base, excerpts) => {
          renders.val += 1
          (renders.val, base.0, base.1, base.2, excerpts)
        })
      content.map2(block_clock, (content, clock_ms) => {
        let (content_version, changes, row, previewing, excerpts) = content
        let (locale, block, editor, owner) = row
        renders.val += 1
        let live_version = renders.val
        let html = @html.memo_by(
          block,
          block => {
            block.render(
              locale~,
              actions,
              clock_ms~,
              content_version~,
              live_version~,
              artifact_view=reference => {
                artifact_file_view(reference, locale, actions.open, owner)
              },
              excerpt_view=excerpt => {
                let (store_owner, store) = excerpts
                let active_store = if store_owner == Some(owner) {
                  store
                } else {
                  ExcerptStore::empty()
                }
                excerpt_file_view(
                  excerpt,
                  active_store,
                  excerpt_specs,
                  locale,
                  actions.open,
                  retry_excerpt,
                  owner,
                )
              },
              changes?=changes.control(block, changes_emit),
              editor?=editor.view(block, locale~, editor_emit),
              begin_edit=editor_emit(BeginEdit),
              user_markdown={ previewing, toggle: markdown_emit(()), },
            )
          },
          by=_ => live_version,
        )
        (block.key.wire(), html)
      })
    },
    by=pair => pair.1.branch_key(),
  )
  let revision_signal = excerpt_revision_signal(input, emit)
  let status_clock = clock.map3(
    blocks.map(blocks => {
      blocks.iter().any(pair => pair.1.has_live_minimal_process())
    }),
    revision_signal,
    (clock_ms, live_in_process, _) => (clock_ms, live_in_process),
  )
  state.view4(input, rendered, status_clock, (
    state,
    input,
    rendered,
    status_clock,
  ) => {
    let (clock_ms, live_in_process) = status_clock
    // Incremental input changes do not refresh local subscriptions.
    localization.set_language(transcript_editor_language(input.locale))
    let next_artifact_context = artifact_host_context(input)
    if synced_artifact_context.val != Some(next_artifact_context) {
      synced_artifact_context.val = Some(next_artifact_context)
      sync_artifact_frames_context(
        next_artifact_context.theme,
        next_artifact_context.locale.tag(),
        next_artifact_context.font_size,
      )
      sync_artifact_frame_errors(
        state.artifact_files,
        input.artifact_owner().key(),
        input.locale,
      )
    }
    if jump is Some(binding) {
      binding.present(
        if state.pinned {
          None
        } else {
          Some(ui(input.locale, JumpLatest))
        },
      )
    }
    transcript_view(
      locale=input.locale,
      input,
      pinned=state.pinned,
      overview=state.overview,
      overview_emit=emit.map(msg => Overview(msg)),
      stream=keyed_stream(
        rendered,
        if live_in_process {
          None
        } else {
          let streaming_prose = input.minimal &&
            (
              (input.streaming_response is Some(text) && !text.is_blank()) ||
              (
                input.items is [.., last] &&
                last.streaming &&
                last.item.kind is Assistant(prose=Some(text), calls=[], ..) &&
                !text.is_blank()
              )
            )
          input.run.bind(run => {
            if streaming_prose && run.stage is (Thinking | Working) {
              None
            } else {
              Some(run_status_row(input.locale, run, clock_ms))
            }
          })
        },
      ),
      on_jump_latest=emit(JumpToLatest),
    )
  })
}

///|
/// The shell owns dismissal (including click-away and Escape). Use manual mode
/// before opening RUI's native popover so light-dismiss cannot bypass the shell.
fn show_empty_project_menu_after_render() -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if @dom.document().get_element_by_id(EmptyProjectMenuId).to_option()
        is Some(element) &&
        element.to_html_element() is Some(menu) {
        menu.set_popover(Some("manual"))
        menu.show_popover()
      }
      if @dom.document().get_element_by_id(EmptyProjectSearchId).to_option()
        is Some(search) {
        if search.to_html_element() is Some(element) {
          element.focus()
        }
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn focus_empty_project_trigger_after_render() -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if @dom.document().get_element_by_id(EmptyProjectTriggerId).to_option()
        is Some(trigger) {
        if trigger.to_html_element() is Some(element) {
          element.focus()
        }
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// Scroll the transcript to its tail after the next render. The root issues
/// this when Send accepts a prompt or a steer, before the durable User item
/// arrives, so early streamed work is immediately visible. The scroll it
/// causes reaches the component's own listener, which records the pin.
pub fn scroll_to_latest() -> @cmd.Cmd {
  scroll_after_render()
}

///|
fn scroll_after_render(
  mounted~ : () -> Bool = () => true,
  finish? : (Bool) -> Unit,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if mounted() &&
        @dom.document().get_element_by_id("transcript").to_option()
        is Some(transcript) {
        transcript.set_scroll_top(transcript.get_scroll_height())
        if finish is Some(done) {
          done(true)
        }
      } else if finish is Some(done) {
        done(false)
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// Whether a scroll event changes the Model's pin. Reaching the tail always
/// counts. Leaving it only counts when the offset moved up: growth inside an
/// animating disclosure can make a programmatic follow stale by the time its
/// scroll event is dispatched, and the event then reads a taller scroller
/// while the reader never left the tail.
fn reports_pin(position_pinned : Bool, pinned : Bool, moved_up : Bool) -> Bool {
  position_pinned != pinned && (position_pinned || moved_up)
}

///|
/// Keep the overview rail's own scrolled window on the active tick. This
/// writes only the rail: scroll_into_view would also move the transcript
/// scroller whose position selected the active turn.
fn reveal_active_overview_tick() -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      guard @dom.document().query_selector(".overview-rail").to_option()
        is Some(rail) else {
        return
      }
      guard rail.query_selector(".overview-tick.active") is Some(tick) else {
        return
      }
      let rail_rect = rail.get_bounding_client_rect()
      let tick_rect = tick.get_bounding_client_rect()
      let above = tick_rect.get_top() - rail_rect.get_top()
      let below = tick_rect.get_bottom() - rail_rect.get_bottom()
      if above < 0 {
        rail.set_scroll_top(rail.get_scroll_top() + above)
      } else if below > 0 {
        rail.set_scroll_top(rail.get_scroll_top() + below)
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// The user turn under the reading line, as the overview names it.
fn visible_turn(transcript : @dom.Element) -> @transcript_overview.TurnKey? {
  guard @dom.document().get_element_by_id("transcript-overview").to_option()
    is Some(overview) &&
    overview.get_client_height() > 0.0 else {
    return None
  }
  let reference = transcript.get_bounding_client_rect().get_top() +
    transcript.get_client_height() * 0.35
  let bubbles = transcript.query_selector_all(".msg.user")
  let mut low = 0
  let mut high = bubbles.length() - 1
  let mut found : Int32? = None
  while low <= high {
    let middle = low + (high - low) / 2
    if bubbles
      .item(middle.to_double())
      .unwrap()
      .get_bounding_client_rect()
      .get_top() <=
      reference {
      found = Some(middle)
      low = middle + 1
    } else {
      high = middle - 1
    }
  }
  guard found is Some(index) else { return None }
  bubbles
  .item(index.to_double())
  .unwrap()
  .get_attribute("id")
  .bind(@transcript_overview.TurnKey::from_anchor)
}

///|
/// Jump one overview tick inside the transcript without moving any ancestor
/// scroller, then report the settled pin and active turn even when the write
/// was clamped and produced no scroll event.
fn scroll_turn_into_view(
  emit : @cmd.Emit[Msg],
  key : @transcript_overview.TurnKey,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    scheduler => {
      guard @dom.document().get_element_by_id("transcript").to_option()
        is Some(transcript) else {
        return
      }
      guard @dom.document().get_element_by_id(key.anchor()).to_option()
        is Some(bubble) else {
        return
      }
      let offset = bubble.get_bounding_client_rect().get_top() -
        transcript.get_bounding_client_rect().get_top()
      transcript.set_scroll_top(transcript.get_scroll_top() + offset - 10.0)
      scheduler.add(emit(Pinned(is_scroll_pinned(transcript))))
      scheduler.add(emit(Overview(ActiveChanged(visible_turn(transcript)))))
    },
    kind=@cmd.after_render,
  )
}

///|
/// Re-read the overview highlight after content or geometry changed. `current`
/// is the Model's active turn; an unchanged reading is not re-reported.
/// Folding content can put an unpinned reader at the bottom without changing
/// scrollTop, so no scroll event arrives to clear the jump-to-latest button.
fn report_visible_turn_after_render(
  emit : @cmd.Emit[Msg],
  current~ : @transcript_overview.TurnKey?,
  unpinned~ : Bool = false,
) -> @cmd.Cmd {
  @cmd.custom_cmd(
    scheduler => {
      guard @dom.document().get_element_by_id("transcript").to_option()
        is Some(transcript) else {
        return
      }
      let active = visible_turn(transcript)
      if unpinned && is_scroll_pinned(transcript) {
        scheduler.add(emit(Pinned(true)))
      }
      if active != current {
        scheduler.add(emit(Overview(ActiveChanged(active))))
      }
    },
    kind=@cmd.after_render,
  )
}

///|
fn excerpt_revision_signal(
  input : @rabbita.Val[Input],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[Unit] {
  // Input changes do not refresh subscriptions on `create_state_with_input`.
  // Key a reactive child state by `(artifact_owner, excerpt_revision)` so every
  // revision bump mounts once and dispatches `ExcerptRevisionChanged` even when
  // the transcript DOM is otherwise unchanged.
  input
  .map(input => (input.artifact_owner().key(), input.excerpt_revision))
  .switch_by(by=pair => "\{pair.0}:\{pair.1}", _ => {
    let (signal, _) = @rabbita.create_state_with_init(
      init=_ => ((), emit(ExcerptRevisionChanged)),
      update=(_, _ : Unit, _) => ((), @cmd.none),
    )
    signal
  })
}

///|
priv suberror TranscriptSubscription {
  TranscriptSubscription(
    emit~ : @cmd.Emit[Msg],
    departed~ : @cmd.Emit[ScrollPosition],
    artifact_owner~ : String,
    artifact_context~ : @cmd.Emit[ArtifactInteraction],
    load_older~ : @cmd.Cmd?,
    localization~ : @localization.Localization,
    artifact_fetches~ : ArtifactFetchScope,
    excerpt_fetches~ : ArtifactFetchScope,
    // The Model's current reading, refreshed after every message. The scroll
    // listener reports only readings that differ from it, so the Model is the
    // single source of truth and no cache can drift from it.
    pinned~ : Bool,
    active~ : @transcript_overview.TurnKey?,
  )
}

///|
/// Scroll position and rendered-content growth are DOM signals owned by the
/// transcript. Keeping both in this component means the application no longer
/// forwards a synthetic "content changed" message into child state.
fn transcript_subscription(
  model : Model,
  emit : @cmd.Emit[Msg],
  departed : @cmd.Emit[ScrollPosition],
  artifact_context : @cmd.Emit[ArtifactInteraction],
  load_older : @cmd.Cmd?,
  localization : @localization.Localization,
  artifact_fetches : ArtifactFetchScope,
  excerpt_fetches : ArtifactFetchScope,
) -> @sub.Sub {
  @sub.custom_sub(
    "transcript-dom",
    @sub.Local,
    TranscriptSubscription(
      emit~,
      departed~,
      artifact_owner=model.artifact_owner.key(),
      artifact_context~,
      load_older~,
      localization~,
      artifact_fetches~,
      excerpt_fetches~,
      pinned=model.pinned,
      active=model.overview.active,
    ),
    transcript_sub_loader,
  )
}

///|
fn transcript_sub_loader(
  payload : Error,
  scheduler : &@cmd.Scheduler,
) -> @sub.RunningSub? {
  match payload {
    TranscriptSubscription(
      emit~,
      departed~,
      artifact_owner~,
      artifact_context~,
      load_older~,
      localization~,
      artifact_fetches~,
      excerpt_fetches~,
      pinned~,
      active~,
    ) => {
      let mut emit = emit
      let mut departed = departed
      let mut artifact_owner = artifact_owner
      let mut artifact_context = artifact_context
      let mut load_older = load_older
      let mut pinned = pinned
      let mut active = active
      // The last scroller offset this listener saw. Growth inside an animated
      // disclosure makes a programmatic scroll to the tail stale before its
      // scroll event is dispatched: the event sees the newer, taller content
      // and would report the reader as unpinned. Only an offset that moved up
      // can be the reader leaving the tail; a stale follow moved down or not
      // at all.
      let mut last_top = 0.0
      let target = @dom.document().as_event_target()
      let listener : @dom.Listener = event => {
        guard event.target().to_element() is Some(element) &&
          element.get_property("id").to_option() is Some("transcript") else {
          return
        }
        let top = element.get_scroll_top()
        let moved_up = top < last_top
        last_top = top
        if moved_up && top <= 4.0 && load_older is Some(command) {
          scheduler.add(command)
        }
        // Report only what differs from the Model. Its next message brings
        // the same value back through `update_tagger`; assigning here just
        // keeps a burst of scroll events from repeating the report meanwhile.
        let position_pinned = is_scroll_pinned(element)
        if reports_pin(position_pinned, pinned, moved_up) {
          pinned = position_pinned
          scheduler.add(emit(Pinned(position_pinned)))
        }
        let visible = visible_turn(element)
        if visible != active {
          active = visible
          scheduler.add(emit(Overview(ActiveChanged(visible))))
        }
      }
      target.add_event_listener_with_options("scroll", listener, capture=true)
      let at_top = (event : @dom.Event) => {
        guard event.target().to_element() is Some(element) &&
          element.closest("#transcript") is Some(transcript) else {
          return false
        }
        if element.closest(".minimal-call-list") is Some(list) &&
          list.get_scroll_top() > 0.0 {
          return false
        }
        transcript.get_scroll_top() <= 4.0
      }
      // When a single turn fits the viewport, an upward gesture produces
      // no scroll event. The same boundary must still be reachable.
      let wheel : @dom.Listener = event => {
        if load_older is Some(command) && upward_wheel(event) && at_top(event) {
          scheduler.add(command)
        }
      }
      let mut touch_y = 0.0
      let touch_start : @dom.Listener = event => {
        touch_y = transcript_touch_y(event)
      }
      let touch_move : @dom.Listener = event => {
        let y = transcript_touch_y(event)
        if load_older is Some(command) && y - touch_y >= 8.0 && at_top(event) {
          scheduler.add(command)
          touch_y = y
        }
      }
      target.add_event_listener_with_options(
        "wheel",
        wheel,
        capture=true,
        passive=true,
      )
      target.add_event_listener_with_options(
        "touchstart",
        touch_start,
        capture=true,
        passive=true,
      )
      target.add_event_listener_with_options(
        "touchmove",
        touch_move,
        capture=true,
        passive=true,
      )
      // Geometry-only changes (disclosure animations, viewport/diagram/artifact
      // resizes) keep a pinned reader at the tail and sync pin/overview state
      // directly without dispatching `ContentRendered` on every frame.
      let on_size_changed = () => {
        guard @dom.document().get_element_by_id("transcript").to_option()
          is Some(transcript) else {
          return
        }
        if pinned {
          transcript.set_scroll_top(transcript.get_scroll_height())
          last_top = transcript.get_scroll_top()
        } else if is_scroll_pinned(transcript) {
          pinned = true
          scheduler.add(emit(Pinned(true)))
        }
        let visible = visible_turn(transcript)
        if visible != active {
          active = visible
          scheduler.add(emit(Overview(ActiveChanged(visible))))
        }
      }
      let observers = TranscriptObservers::install(
        () => scheduler.add(emit(ContentRendered)),
        on_size_changed,
        path => scheduler.add(emit(ImageRequested(path))),
        key => scheduler.add(emit(ExcerptVisible(key))),
        // Establish the baseline before the mounted scroller's first event,
        // including when a conversation restores a nonzero reading position.
        element => last_top = element.get_scroll_top(),
        localization,
      )
      let on_artifact_resize = (frame : @dom.Element, apply_height : () -> Bool) => {
        let transcript = @dom.document()
          .get_element_by_id("transcript")
          .to_option()
        let anchor = match transcript {
          Some(transcript) if !pinned &&
            artifact_above_viewport(frame, transcript) =>
            match capture_anchor(transcript) {
              (Element(offset~, ..), Some(target)) =>
                Some((transcript, target, offset))
              _ => None
            }
          _ => None
        }
        guard apply_height() else { return }
        if anchor is Some((transcript, target, offset)) &&
          target.get_is_connected() &&
          transcript.contains(target.as_node()) {
          ignore(align_scroll_anchor(transcript, target, offset))
        }
        on_size_changed()
        if transcript is Some(transcript) && transcript.get_is_connected() {
          last_top = transcript.get_scroll_top()
        }
      }
      let remove_artifact_listener = artifact_frame_listener(
        on_artifact_resize,
        (owner, interaction) => {
          if owner == artifact_owner {
            scheduler.add(artifact_context(interaction))
          }
        },
        (owner, reference) => {
          if owner == artifact_owner {
            scheduler.add(emit(ArtifactRetryRequested(reference)))
          }
        },
      )
      Some({
        unload: scheduler => {
          artifact_fetches.abort_all()
          excerpt_fetches.abort_all()
          remove_artifact_listener()
          target.remove_event_listener_with_options(
            "scroll",
            listener,
            capture=true,
          )
          target.remove_event_listener_with_options(
            "wheel",
            wheel,
            capture=true,
          )
          target.remove_event_listener_with_options(
            "touchstart",
            touch_start,
            capture=true,
          )
          target.remove_event_listener_with_options(
            "touchmove",
            touch_move,
            capture=true,
          )
          observers.disconnect()
          localization.dispose()
          // The branch is disposed while the incremental graph is read, one
          // step before Rabbita replaces the DOM, so the scroller still shows
          // this conversation. Report where the reader was so a return can
          // put them back there.
          if @dom.document().get_element_by_id("transcript").to_option()
            is Some(transcript) {
            scheduler.add(departed(scroll_position(transcript)))
          }
        },
        update_tagger: payload => {
          guard payload
            is TranscriptSubscription(
              emit=next,
              departed=left,
              artifact_owner=next_artifact_owner,
              artifact_context=next_artifact_context,
              load_older=next_load_older,
              localization=_,
              artifact_fetches=_,
              excerpt_fetches=_,
              pinned=next_pinned,
              active=next_active,
            ) else {
            return
          }
          emit = next
          departed = left
          artifact_owner = next_artifact_owner
          artifact_context = next_artifact_context
          load_older = next_load_older
          pinned = next_pinned
          active = next_active
        },
      })
    }
    _ => None
  }
}

///|
fn transcript_editor_language(locale : @i18n.Locale) -> @localization.Language {
  match locale {
    English => English
    SimplifiedChinese => SimplifiedChinese
    TraditionalChinese => TraditionalChinese
    Japanese => Japanese
    Spanish => Spanish
  }
}

///|
/// Observe the transcript through Rabbita's typed DOM bindings. The document
/// observer only finds the scroller element once Rabbita has inserted it (the
/// subscription starts before the first paint); content growth and geometry
/// are then observed directly on that element, so unrelated page mutations
/// cannot feed back into component updates. Conversation identity is never
/// read back from the DOM: it is fixed for the component's lifetime.
priv struct TranscriptObservers {
  document : @dom.MutationObserver
  content : @dom.MutationObserver
  resize : @dom.ResizeObserver
  mount : TranscriptDomMount
}

///|
/// Owns the browser state borrowed from the currently mounted transcript DOM
/// element. Diagram controls and local-image observation stay outside the
/// Rabbita Model and are disposed before replacement or subscription unload.
priv struct TranscriptDomMount {
  mut element : @dom.Element?
  // The content column inside `element` whose height grows as disclosures
  // animate. Keys can replace it while the scroller element stays mounted.
  mut content : @dom.Element?
  mut diagrams : @diagram_viewport.DiagramViewports?
  renderers : @markdown.DiagramRenderers
  images : @dom.IntersectionObserver
  excerpts : @dom.IntersectionObserver
  on_size_changed : () -> Unit
  localization : @localization.Localization
}

///|
fn TranscriptDomMount::TranscriptDomMount(
  on_size_changed : () -> Unit,
  on_image : (String) -> Unit,
  on_excerpt : (String) -> Unit,
  localization : @localization.Localization,
) -> Self {
  {
    element: None,
    content: None,
    diagrams: None,
    renderers: @markdown.DiagramRenderers(on_size_changed),
    images: transcript_image_observer(on_image),
    excerpts: create_excerpt_observer(on_excerpt),
    on_size_changed,
    localization,
  }
}

///|
fn TranscriptDomMount::is_same_element(
  self : Self,
  next : @dom.Element?,
) -> Bool {
  match (self.element, next) {
    (None, None) => true
    (Some(previous), Some(element)) => previous.is_same_node(element.as_node())
    _ => false
  }
}

///|
/// Replace the borrowed transcript root. Mount the shared controller before
/// observation resumes so its initial toolbar DOM does not feed back as a
/// transcript content change. The image observer scans only this mounted root
/// and requests a bounded host read once an image enters the viewport.
fn TranscriptDomMount::replace(self : Self, next : @dom.Element?) -> Unit {
  self.images.disconnect()
  self.excerpts.disconnect()
  self.renderers.dispose()
  // The caller disconnects the resize observer before a transcript swap.
  self.content = None
  if self.diagrams is Some(diagrams) {
    diagrams.dispose()
  }
  self.diagrams = None
  self.element = next
  if next is Some(element) {
    self.renderers.refresh(
      element,
      dark_mode=element.get_attribute("data-transcript-theme") is Some("dark"),
    )
    self.diagrams = Some(
      @diagram_viewport.DiagramViewports(
        element,
        self.on_size_changed,
        pan_mode_default=true,
        localization=self.localization,
        controls_container=wrapper => {
          wrapper
          .closest(".chat-code-block")
          .bind(block => block.query_selector(".chat-diagram-controls-slot"))
        },
      ),
    )
    observe_transcript_images(self.images, element)
    observe_transcript_excerpts(self.excerpts, element)
  }
}

///|
fn TranscriptDomMount::refresh_content(self : Self) -> Unit {
  if self.element is Some(element) {
    self.renderers.refresh(
      element,
      dark_mode=element.get_attribute("data-transcript-theme") is Some("dark"),
    )
  }
  if self.diagrams is Some(diagrams) {
    diagrams.refresh()
  }
  if self.element is Some(element) {
    observe_transcript_images(self.images, element)
    observe_transcript_excerpts(self.excerpts, element)
  }
}

///|
fn TranscriptDomMount::observe_content(
  self : Self,
  observer : @dom.MutationObserver,
) -> Unit {
  if self.element is Some(element) {
    observer.observe(element.as_node(), child_list=true, subtree=true, attribute_filter=[
      "data-transcript-diagram", "data-transcript-diagram-source", "data-transcript-theme",
      "data-transcript-artifact", "data-artifact-owner", "data-transcript-image",
      "data-transcript-excerpt", "data-excerpt-owner", "data-excerpt-key",
    ])
  }
}

///|
fn TranscriptDomMount::observe_resize(
  self : Self,
  observer : @dom.ResizeObserver,
) -> Unit {
  guard self.element is Some(element) else { return }
  observer.observe(element)
  // The transcript viewport keeps the height its grid row gives it while a
  // disclosure's content box animates open or closed inside. Observe the
  // content column as well, or a pinned reader follows only the start of the
  // animation and lands short of the final tail.
  let next = element.query_selector("#stream")
  let same = match (self.content, next) {
    (None, None) => true
    (Some(previous), Some(content)) => previous.is_same_node(content.as_node())
    _ => false
  }
  guard !same else { return }
  if self.content is Some(previous) {
    observer.unobserve(previous)
  }
  self.content = next
  if next is Some(content) {
    observer.observe(content)
  }
}

///|
fn TranscriptDomMount::dispose(self : Self) -> Unit {
  self.replace(None)
}

///|
fn TranscriptObservers::install(
  on_change : () -> Unit,
  on_size_changed : () -> Unit,
  on_image : (String) -> Unit,
  on_excerpt : (String) -> Unit,
  on_mount : (@dom.Element) -> Unit,
  localization : @localization.Localization,
) -> Self {
  let mount = TranscriptDomMount(
    on_size_changed, on_image, on_excerpt, localization,
  )
  let resize = @dom.ResizeObserver::new((_, _) => on_size_changed())
  let content = @dom.MutationObserver::new((_, observer) => {
    // Reconciliation itself moves the SVG and installs toolbar nodes. Pause
    // this same observer while doing that so those owned mutations cannot
    // schedule a second component render.
    observer.disconnect()
    mount.refresh_content()
    mount.observe_content(observer)
    // Replacing the keyed content column does not replace the scroller, so
    // refresh the layout observation without waiting for another mount.
    mount.observe_resize(resize)
    on_change()
  })
  let attach = () => {
    let next = @dom.document().get_element_by_id("transcript").to_option()
    guard !mount.is_same_element(next) else { return }
    content.disconnect()
    resize.disconnect()
    mount.replace(next)
    mount.observe_content(content)
    mount.observe_resize(resize)
    if next is Some(element) {
      on_mount(element)
      on_change()
    }
  }
  let document = @dom.MutationObserver::new((_, _) => attach())
  if @dom.document().get_document_element() is Some(root) {
    document.observe(root.as_node(), child_list=true, subtree=true)
  }
  // The component may already be mounted when its subscription starts.
  attach()
  { document, content, resize, mount, }
}

///|
fn TranscriptObservers::disconnect(self : Self) -> Unit {
  self.document.disconnect()
  self.content.disconnect()
  self.resize.disconnect()
  self.mount.dispose()
}

///|
// language = javascript
extern "js" fn upward_wheel(event : @dom.Event) -> Bool =
  #| (event) => event.deltaY < 0

///|
// language = javascript
extern "js" fn transcript_touch_y(event : @dom.Event) -> Double =
  #| (event) => event.touches[0]?.clientY ?? 0
