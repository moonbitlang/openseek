///|
priv suberror CloudFilesSubscription {
  CloudFilesSubscription(
    @interop.ConversationIdentity,
    CloudFiles,
    @cmd.Emit[Msg],
  )
}

///|
pub fn FileChange::from_event(item : @protocol.FsEventPayload) -> FileChange? {
  match item.kind_ {
    "modify" => Some(Modified(@pathx.Relative(item.path)))
    "create" => Some(Created(@pathx.Relative(item.path)))
    "remove" => Some(Removed(@pathx.Relative(item.path)))
    "rename" =>
      item.old_path.map(old => {
        Renamed(old=@pathx.Relative(old), new=@pathx.Relative(item.path))
      })
    _ => None
  }
}

///|
fn WatchSelection::body(self : WatchSelection) -> String {
  let body : Json = {
    "files": self.files.map(path => path.0),
    "directories": self.directories.map(path => path.0),
    "recursive": self.recursive,
  }
  body.stringify()
}

///|
fn cloud_watch_id(ctx : Ctx, files : CloudFiles, selection : String) -> String {
  "cloud-files:\{ctx.owner.key()}:\{files.epoch}:\{selection}"
}

///|
pub fn State::accepts_watch(
  self : State,
  ctx : Ctx,
  root : @common.Uri,
  generation : String,
) -> Bool {
  guard ctx.root() == Some(root) else { return false }
  match (self.owner, ctx.owner) {
    (Some(Host(owner)), Host(current)) =>
      owner.channel == current.channel &&
      generation == ctx.watch_identity(self.watch_generation)
    (Some(owner), Cloud(..)) if ctx.owner == owner &&
      ctx.cloud_files is Some(files) &&
      self.cloud_epoch == Some(files.epoch) &&
      self.watch_selection(ctx) is Some(selection) =>
      generation == cloud_watch_id(ctx, files, selection.body())
    _ => false
  }
}

///|
/// The stream belongs to the authenticated session, independent of the read
/// epoch advanced by invalidation. Hidden documents stay cached and lazy.
fn cloud_files_subscription(
  state : State,
  ctx : Ctx,
  emit : @cmd.Emit[Msg],
) -> @sub.Sub {
  guard ctx.owner is @interop.Cloud(session~, ..) &&
    ctx.cloud_files is Some(files) &&
    ctx.root() is Some(root) &&
    state.watch_selection(ctx) is Some(selection) else {
    return @sub.none
  }
  let body = selection.body()
  let generation = cloud_watch_id(ctx, files, body)
  @sub.custom_sub(
    generation,
    Local,
    CloudFilesSubscription(ctx.owner, files, emit),
    (payload, scheduler) => {
      guard payload is CloudFilesSubscription(owner, files, emit) else {
        return None
      }
      let mut emit = emit
      let active = Ref(true)
      let client : Ref[@http.Client?] = Ref(None)
      @js.Promise::from_async(() => {
        let mut legacy = false
        while active.val {
          let retry = try {
            @cloud_client.watch_files(
              files.token,
              session,
              if legacy {
                None
              } else {
                Some(body)
              },
              opened => client.val = Some(opened),
              () => active.val,
              events => {
                if active.val {
                  scheduler.add(
                    emit(
                      if legacy {
                        WorkspaceInvalidated(owner~, auth_epoch=files.epoch)
                      } else {
                        FsChanged(
                          root~,
                          generation~,
                          changes=events.map(items => {
                            items.filter_map(FileChange::from_event)
                          }),
                        )
                      },
                    ),
                  )
                }
              },
              published=(path, diagnostics) => {
                if active.val {
                  scheduler.add(
                    emit(
                      CloudDiagnosticsPublished(
                        root~,
                        generation~,
                        path~,
                        diagnostics~,
                      ),
                    ),
                  )
                }
              },
            )
            true
          } catch {
            @cloud_client.RequestError(Http(405)) if !legacy => {
              legacy = true
              continue
            }
            @cloud_client.RequestError(Unauthorized | Http(404)) => false
            _ => true
          }
          client.val = None
          guard active.val else { break }
          guard retry else { break }
          @async.sleep(1500)
        }
      })
      |> ignore
      Some({
        unload: _ => {
          active.val = false
          if client.val is Some(client) {
            client.close()
          }
        },
        update_tagger: payload => {
          if payload is CloudFilesSubscription(_, _, next) {
            emit = next
          }
        },
      })
    },
  )
}
