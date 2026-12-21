///|
/// Credentials stay in the live context, never in document URIs or caches.
#derive(Eq)
pub(all) struct CloudFiles {
  epoch : Int32
  token : String
}

///|
/// Cloud document URIs use a virtual `/` root; model references use paths
/// relative to that session's workspace. Host references keep their path.
fn reference_file(
  owner : @interop.ConversationIdentity,
  path : @common.Uri,
) -> String {
  match owner {
    Host(_) => path.path
    Cloud(..) => {
      let relative = path.path
        .strip_prefix("/")
        .unwrap_or(path.path.clamped_view())
        .to_owned()
      if path.scheme == "openseek-cloud-artifact" {
        @workspace_file_ref.artifact_display_path(relative)
      } else {
        relative
      }
    }
  }
}

///|
fn Doc::cloud_signature(
  self : Doc,
  owner : @interop.ConversationIdentity,
) -> String? {
  guard owner is @interop.Cloud(..) else { return None }
  match self.state {
    TabLoaded(sig~, ..)
    | TabOffice(sig~, ..)
    | TabPdf(sig~, ..)
    | TabImage(sig~, ..) => Some(sig)
    _ => None
  }
}

///|
fn State::surface_epoch(
  self : State,
  owner : @interop.ConversationIdentity,
) -> Int32 {
  match owner {
    Host(_) => self.request_epoch
    Cloud(..) => self.cloud_surface_epoch
  }
}

///|
fn State::accepts_surface_epoch(
  self : State,
  ctx : Ctx,
  owner : @interop.ConversationIdentity,
  epoch : Int32,
) -> Bool {
  self.surface_epoch(owner) == epoch &&
  (match owner {
    Host(_) => true
    Cloud(..) =>
      ctx.cloud_files is Some(files) && self.cloud_epoch == Some(files.epoch)
  })
}

///|
priv suberror SourceError {
  SourceError(Failure)
}

///|
async fn check_source(
  owner : @interop.ConversationIdentity,
  cloud : CloudFiles?,
  path : @common.Uri,
  sig : String,
) -> Bool {
  if owner is @interop.Cloud(account~, session~) &&
    cloud is Some(_) &&
    @resource.cloud_stdlib_root(@cloud.cloud_origin, account, session)
    is Some(root) &&
    @resource.relative_to(path, root) is Some(_) {
    return false
  }
  guard owner is @interop.Cloud(account~, session~) && cloud is Some(cloud) else {
    raise SourceError(CloudFileOwnershipLost)
  }
  let (relative, scope) = if @resource.cloud_root(
      @cloud.cloud_origin, account, session,
    )
    is Some(root) &&
    @resource.relative_to(path, root) is Some(relative) {
    (relative, @protocol.CloudFileScope::Workspace)
  } else if @resource.cloud_artifact_root(@cloud.cloud_origin, account, session)
    is Some(root) &&
    @resource.relative_to(path, root) is Some(relative) {
    (relative, @protocol.CloudFileScope::Artifact)
  } else {
    raise SourceError(CloudFileOwnershipLost)
  }
  @cloud.file_unchanged(cloud.token, session, relative.0, sig, scope~) catch {
    @cloud.RequestError::RequestError(failure) =>
      raise SourceError(Cloud(failure))
    _ => raise SourceError(Cloud(@cloud.Failure::Unreachable))
  }
}

///|
async fn read_source(
  owner : @interop.ConversationIdentity,
  cloud : CloudFiles?,
  path : @common.Uri,
  allow_large~ : Bool = false,
) -> @protocol.ReadFileReply {
  match owner {
    Host(owner) => {
      guard @resource.belongs_to(path, owner.channel) else {
        raise SourceError(HostFileOwnerChanged)
      }
      @interop.bridge_request(owner.channel, @commands.fs_read_file, {
        max_bytes: None,
        path: path.path,
        root: None,
      }) catch {
        error => raise SourceError(Bridge(@interop.bridge_problem(error)))
      }
    }
    Cloud(account~, session~) => {
      guard cloud is Some(cloud) else {
        raise SourceError(CloudFileOwnershipLost)
      }
      try {
        if @resource.cloud_root(@cloud.cloud_origin, account, session)
          is Some(root) &&
          @resource.relative_to(path, root) is Some(relative) {
          @cloud.read_file(cloud.token, session, relative.0, allow_large~)
        } else if @resource.cloud_artifact_root(
            @cloud.cloud_origin, account, session,
          )
          is Some(root) &&
          @resource.relative_to(path, root) is Some(relative) {
          @cloud.read_file(
            cloud.token,
            session,
            relative.0,
            allow_large~,
            scope=Artifact,
          )
        } else if @resource.cloud_stdlib_root(
            @cloud.cloud_origin, account, session,
          )
          is Some(root) &&
          @resource.relative_to(path, root) is Some(relative) {
          @cloud_client.read_moonide_source(
            cloud.token,
            session,
            relative.0,
            allow_large~,
          )
        } else {
          raise SourceError(CloudFileOwnershipLost)
        }
      } catch {
        SourceError(failure) => raise SourceError(failure)
        @cloud.RequestError::RequestError(failure) =>
          raise SourceError(Cloud(failure))
        _ => raise SourceError(Cloud(@cloud.Failure::Unreachable))
      }
    }
  }
}

///|
/// Only the currently displayed Cloud size notice can authorize one read.
fn State::large_preview_file(self : State, ctx : Ctx) -> (@common.Uri, Doc)? {
  guard ctx.owner is @interop.Cloud(..) &&
    ctx.cloud_files is Some(_) &&
    ctx.panel_open &&
    self.owner == Some(ctx.owner) &&
    ctx.active_history_diff is None &&
    ctx.active_file is Some(path) &&
    self.docs.get(path)
    is Some({ state: TabOversized, review: None, stale: false, .. } as doc) else {
    return None
  }
  Some((path, doc))
}

///|
async fn read_directory_source(
  owner : @interop.ConversationIdentity,
  cloud : CloudFiles?,
  root : @common.Uri,
  path : @pathx.Relative,
) -> @cloud_client.DirectoryListing {
  match owner {
    Host(owner) => {
      guard @resource.belongs_to(root, owner.channel) else {
        raise SourceError(HostDirectoryOwnerChanged)
      }
      let reply : @protocol.ReadDirReply = @interop.bridge_request(
        owner.channel,
        @commands.fs_read_directory,
        { path: @resource.join_relative(root, path).path, },
      ) catch {
        error => raise SourceError(Bridge(@interop.bridge_problem(error)))
      }
      { entries: reply.entries, directories: {}, }
    }
    Cloud(account~, session~) => {
      guard cloud is Some(cloud) &&
        @resource.cloud_root(@cloud.cloud_origin, account, session) ==
        Some(root) else {
        raise SourceError(CloudDirectoryOwnershipLost)
      }
      @cloud.read_directory(cloud.token, session, path.0) catch {
        @cloud.RequestError::RequestError(failure) =>
          raise SourceError(Cloud(failure))
        _ => raise SourceError(Cloud(@cloud.Failure::Unreachable))
      }
    }
  }
}

///|
/// Keep one request per three-level subtree. Parents sort before their descendants.
fn cloud_directory_roots(
  paths : Array[@pathx.Relative],
) -> Array[@pathx.Relative] {
  let sorted = paths.copy()
  sorted.sort_by((a, b) => a.0.lexical_compare(b.0))
  let roots : Set[@pathx.Relative] = Set([])
  let requests = []
  for path in sorted {
    let parent = FileChange::parent(path)
    if !roots.contains(path) &&
      !roots.contains(parent) &&
      !roots.contains(FileChange::parent(parent)) {
      roots.insert(path)
      requests.push(path)
    }
  }
  requests
}

///|
/// File events, manual refreshes and settled generations share invalidation,
/// keeping background tabs lazy.
fn refresh_cloud_files(
  dispatch : @cmd.Emit[Msg],
  state : State,
  ctx : Ctx,
) -> (@cmd.Cmd, State) {
  guard ctx.owner is @interop.Cloud(..) &&
    state.owner == Some(ctx.owner) &&
    ctx.root() is Some(root) else {
    return (@cmd.none, state)
  }
  let epoch = state.request_epoch + 1
  // This refresh advances the request epoch, retiring any earlier scan.
  // Restart an active index in the new epoch while retaining ready paths.
  let index = match state.index {
    IndexLoading(..) => IndexLoading(refresh_again=false)
    IndexReady(files~, truncated~, ..) =>
      IndexReady(files~, truncated~, refreshing=true, refresh_again=false)
    index => index
  }
  let directories = if ctx.panel_open {
    [@pathx.Relative::root(), ..state.children.keys(), ..state.expanded]
  } else {
    []
  }
  let children = if ctx.panel_open { state.children } else { Map([]) }
  let requests = cloud_directory_roots(directories)
  let commands = requests.map(path => {
    read_directory(
      dispatch,
      cached=children,
      ctx.owner,
      epoch,
      path,
      root=Some(root),
      cloud?=ctx.cloud_files,
    )
  })
  if index is (IndexLoading(..) | IndexReady(refreshing=true, ..)) {
    commands.push(
      list_files(
        dispatch,
        ctx.owner,
        epoch,
        root=Some(root),
        cloud?=ctx.cloud_files,
      ),
    )
  }
  let docs = state.docs.map((_, doc) => { ..doc, stale: true, })
  if ctx.panel_open &&
    ctx.active_file is Some(path) &&
    docs.get(path) is Some(doc) &&
    doc.review.map_or(true, review => review.selected.has_working_tree_file()) {
    docs[path] = doc.prepare_read()
    commands.push(
      read_file(
        dispatch,
        ctx.owner,
        epoch,
        path,
        doc.name,
        range=None,
        cloud?=ctx.cloud_files,
        cached_sig?=doc.cloud_signature(ctx.owner),
        review_generation?=doc.review.map(review => review.working_generation),
      ),
    )
  }
  let next = {
    ..state,
    request_epoch: epoch,
    review_progress: [],
    review_active_hunk: None,
    review_hunk_ready: None,
    index,
    docs,
    children,
    loading: requests,
    removed_directory_reads: Map([]),
    directory_errors: Map([]),
    error: None,
  }
  let (review, next) = if changes_live(next, ctx) {
    refresh_changes(dispatch, next, ctx)
  } else {
    (@cmd.none, next)
  }
  // A branch switch can leave HEAD unchanged. Refresh its name on workspace
  // invalidation even when no Changes poll would detect a different commit.
  let (graph, next) = if ctx.cloud_overview_open {
    refresh_git_graph(dispatch, next, ctx, background=true)
  } else {
    (@cmd.none, next)
  }
  (@cmd.batch([@cmd.batch(commands), review, graph]), next)
}

///|
/// Reuse the host's typed review contracts. Cloud derives the workspace and
/// session from its authenticated URL, so neither host routing field is sent.
async fn[Payload : ToJson, Reply : FromJson] read_review_source(
  owner : @interop.ConversationIdentity,
  cloud : CloudFiles?,
  command : @commands.Command[Payload, Reply],
  payload : Payload,
  endpoint~ : String,
) -> Reply {
  match owner {
    Host(owner) => @interop.bridge_request(owner.channel, command, payload)
    Cloud(session~, ..) => {
      guard cloud is Some(cloud) else {
        raise SourceError(CloudFileOwnershipLost)
      }
      let body = payload.to_json()
      if body is Object(fields) {
        fields.remove("workspace")
        fields.remove("session")
      }
      let (response, data) = @http.request(
        @cloud.cloud_origin +
        "/v1/sessions/\{@uri.encode_component(session)}/review/\{endpoint}",
        Post,
        {
          "Content-Type": "application/json",
          "Authorization": "Bearer \{cloud.token}",
        },
        body.stringify(),
      ) catch {
        _ => raise @cloud_client.RequestError(@cloud_client.Unreachable)
      }
      match response.code {
        200 | 201 | 204 => ()
        401 => @cloud_client.check_status(response.code)
        _ => {
          // Review conflicts concern Git snapshots, not chat generation.
          let message = data.text() catch { _ => "" }
          guard !message.is_blank() else {
            raise @cloud_client.RequestError(@cloud_client.Http(response.code))
          }
          raise SourceError(
            Diagnostic("HTTP \{response.code}: \{message.trim()}"),
          )
        }
      }
      let json = data.json() catch {
        _ => raise @cloud_client.RequestError(@cloud_client.Malformed)
      }
      @json.from_json(json) catch {
        _ => raise @cloud_client.RequestError(@cloud_client.Malformed)
      }
    }
  }
}

///|
fn review_error_text(error : Error, locale : @i18n.Locale) -> String {
  match error {
    @cloud_client.RequestError(failure) => failure.text(locale)
    SourceError(failure) => failure.text(locale)
    _ => @interop.bridge_error_text(error)
  }
}
