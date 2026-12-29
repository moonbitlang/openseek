// The editor side-panel's filesystem calls: list a directory and read a file
// under the active conversation's concrete root, through the host's
// `read_directory` / `read_file` ops. Each request sends the fully composed
// absolute target. Each reply carries the full conversation
// owner and path it answers so a reply that lost a device/session switch can
// be discarded.

///|
/// List `path` (relative to `root`; "" is the root) and
/// fold the entries back as `DirLoaded`.
fn read_directory(
  dispatch : @cmd.Emit[Msg],
  owner : @interop.ConversationIdentity,
  epoch : Int32,
  path : @pathx.Relative,
  root~ : @common.Uri?,
  cloud? : CloudFiles,
) -> @cmd.Cmd {
  guard root is Some(root) else { return @cmd.none }
  if owner is @interop.Host(host) && !@resource.belongs_to(root, host.channel) {
    return @cmd.none
  }
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = read_directory_source(owner, cloud, root, path) catch {
        error => {
          let message = match error {
            SourceError(message) => message
            _ => Bridge(@interop.bridge_problem(error))
          }
          scheduler.add(dispatch(DirFailed(owner~, epoch~, path~, message~)))
          return
        }
      }
      let entries = reply.entries.filter_map(entry => {
        FileEntry::from_reply(entry, path)
      })
      scheduler.add(dispatch(DirLoaded(owner~, epoch~, path~, entries~)))
    })
    |> ignore
  })
}

///|
/// Load the workspace snapshot used by file-completion consumers.
/// The request carries this panel incarnation's owner and epoch so the update
/// loop can reject a reply that outlived a conversation or worktree switch.
fn list_files(
  dispatch : @cmd.Emit[Msg],
  owner : @interop.ConversationIdentity,
  epoch : Int32,
  root~ : @common.Uri?,
  cloud? : CloudFiles,
) -> @cmd.Cmd {
  match owner {
    Host(host) =>
      @files.Request(host.channel, host.session, root).run(
        (files, truncated) => {
          dispatch(FilesIndexed(owner~, epoch~, files~, truncated~))
        },
        () => dispatch(FileIndexFailed(owner~, epoch~)),
      )
    Cloud(account~, session~) => {
      guard root is Some(root) &&
        cloud is Some(cloud) &&
        @resource.cloud_root(@cloud.cloud_origin, account, session) ==
        Some(root) else {
        return @cmd.none
      }
      @cmd.custom_cmd(scheduler => {
        @js.Promise::from_async(() => {
          let paths = @cloud.read_file_index(cloud.token, session) catch {
            _ => {
              scheduler.add(dispatch(FileIndexFailed(owner~, epoch~)))
              return
            }
          }
          let files = paths.map(path => @pathx.Relative(path))
          scheduler.add(
            dispatch(FilesIndexed(owner~, epoch~, files~, truncated=false)),
          )
        })
        |> ignore
      })
    }
  }
}

///|
/// Read `path` and fold its contents back as `FileLoaded`. `name` is the
/// entry's display name, forwarded for the viewer's title and language guess.
/// `range`, when present (a symbol jump's target), is forwarded for the
/// viewer to reveal and select once loaded. A transcript link also carries
/// its click generation so a late reply cannot move the viewer after a newer
/// navigation. Its content may still settle a loading background tab so the
/// tab is not stranded. `annotation` (an annotation chip's comment) rides
/// along the same way, re-shown as an editor bubble over that range.
fn read_file(
  dispatch : @cmd.Emit[Msg],
  owner : @interop.ConversationIdentity,
  epoch : Int32,
  path : @common.Uri,
  name : String,
  file_link_generation? : Int32,
  review_generation? : Int32,
  range~ : @common.Range?,
  annotation? : String,
  cloud? : CloudFiles,
  allow_large~ : Bool = false,
  cached_sig? : String,
  attachment? : @protocol.AttachmentSource,
) -> @cmd.Cmd {
  if attachment is Some(AttachmentBytes(data_base64~, ..)) {
    return dispatch(
      FileLoaded(
        owner~,
        epoch~,
        path~,
        name~,
        file=preview_content(name, data_base64, path.path),
        file_link_generation~,
        review_generation~,
        range~,
        annotation~,
      ),
    )
  }
  let source_path = match (owner, attachment) {
    (@interop.Host({ channel: Local, .. }), Some(AttachmentPath(raw))) =>
      @resource.of_path(@interop.Local, raw).unwrap_or(path)
    _ => path
  }
  if owner is @interop.Host(host) &&
    !@resource.belongs_to(source_path, host.channel) {
    // Settle the request through the same typed failure path as an async
    // bridge rejection. Review-loading tabs deliberately do not start an
    // untagged duplicate read on activation, so a silent no-op here would
    // otherwise strand the paired working side during a host migration.
    return dispatch(
      FileFailed(
        owner~,
        epoch~,
        path~,
        file_link_generation~,
        review_generation~,
        message=HostFileOwnerChanged,
      ),
    )
  }
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = try {
        if cached_sig is Some(sig) {
          let unchanged = check_source(owner, cloud, path, sig)
          scheduler.add(
            dispatch(
              FileVersionChecked(owner~, epoch~, path~, sig~, unchanged~),
            ),
          )
          return
        }
        read_source(owner, cloud, source_path, allow_large~)
      } catch {
        error => {
          let message = match error {
            SourceError(message) => message
            _ => Bridge(@interop.bridge_problem(error))
          }
          scheduler.add(
            dispatch(
              FileFailed(
                owner~,
                epoch~,
                path~,
                file_link_generation~,
                review_generation~,
                message~,
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          FileLoaded(
            owner~,
            epoch~,
            path~,
            name~,
            file=FileContent::from_reply(reply),
            file_link_generation~,
            review_generation~,
            range~,
            annotation~,
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
/// Ask the session workspace to run `moon tree --package --json` beside an
/// exact `moon.mod`. This auxiliary failure is kept separate from the source
/// read so the editable manifest remains available when Moon cannot render it.
fn read_package_graph(
  dispatch : @cmd.Emit[Msg],
  ctx : Ctx,
  path : @common.Uri,
  generation : Int32,
) -> @cmd.Cmd {
  let owner = ctx.owner
  let epoch = ctx.request_epoch
  guard navigation_context_for_file(
      owner,
      ctx.root(),
      path,
      cloud?=ctx.cloud_files,
    )
    is Some(context) &&
    ctx.relative(path) is Some(relative) else {
    return dispatch(
      PackageGraphRequestFailed(
        owner~,
        epoch~,
        path~,
        generation~,
        message="file root moved to another host before package graph request",
      ),
    )
  }
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = request_moonide(
        context,
        path,
        @commands.moon_package_graph,
        { session: owner.session(), root: context.root.path, path: relative.0, },
        "package-graph",
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              PackageGraphRequestFailed(
                owner~,
                epoch~,
                path~,
                generation~,
                message=review_error_text(error, ctx.locale),
              ),
            ),
          )
          return
        }
      }
      let message = match reply {
        PackageGraphSource(source~) =>
          PackageGraphRequestLoaded(owner~, epoch~, path~, generation~, source~)
        PackageGraphError(message~) =>
          PackageGraphRequestFailed(
            owner~,
            epoch~,
            path~,
            generation~,
            message~,
          )
      }
      scheduler.add(dispatch(message))
    })
    |> ignore
  })
}

///|
/// A workspace-relative path's final `/`-segment, for a mention chip's jump
/// target — it carries only the path, not a display name.
pub fn basename(path : @pathx.Relative) -> String {
  match [..path.0.split("/")] {
    [] => path.0
    [.., last] => last.to_owned()
  }
}

///|
/// An entry's workspace-relative path: the parent directory's path joined with
/// the entry name ("" parent = workspace root, so the child path is `name`).
fn child_path(parent : @pathx.Relative, name : String) -> @pathx.Relative {
  if parent.is_root() {
    Relative(name)
  } else {
    Relative("\{parent.0}/\{name}")
  }
}

///|
/// Convert one typed directory row into the panel's path-aware entry.
fn FileEntry::from_reply(
  entry : @protocol.DirEntry,
  parent : @pathx.Relative,
) -> FileEntry? {
  guard !entry.name.is_empty() else { return None }
  Some({
    name: entry.name,
    path: child_path(parent, entry.name),
    is_dir: entry.is_dir,
  })
}

///|
fn preview_content(
  name : String,
  data_base64 : String,
  sig : String,
) -> FileContent {
  if @protocol.office_media_type(name) is Some(media_type) {
    return Office(data_base64~, media_type~, sig~)
  }
  let bytes = @base64.decode(data_base64) catch { _ => return Binary }
  if (Some(@wire.Image::from_bytes(bytes)) catch { _ => None }) is Some(image) {
    return Raster(url=image.data_url(), sig~)
  }
  let content = @utf8.decode(bytes) catch { _ => return Binary }
  Content(content~, sig~)
}

///|
fn FileContent::from_reply(reply : @protocol.ReadFileReply) -> FileContent {
  match reply {
    @protocol.Binary => Binary
    @protocol.Oversized => Oversized
    // All supported binary previews use the original bytes from this read.
    @protocol.BinaryContent(data_base64~, media_type~, sig~) =>
      if is_office_media_type(media_type) {
        Office(data_base64~, media_type~, sig~)
      } else {
        let image = Some(@wire.Image::from_base64(media_type~, data_base64)) catch {
          _ => None
        }
        match image {
          Some(image) => Raster(url=image.data_url(), sig~)
          None => Binary
        }
      }
    // The host echoes the requested path as `absolute`; the document key
    // already names it, so the echo is not read.
    @protocol.Content(content~, sig~, ..) => Content(content~, sig~)
  }
}

///|
fn is_office_media_type(media_type : String) -> Bool {
  media_type ==
  "application/vnd.openxmlformats-officedocument.wordprocessingml.document" ||
  media_type ==
  "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" ||
  media_type ==
  "application/vnd.openxmlformats-officedocument.presentationml.presentation" ||
  media_type == "application/pdf"
}

///|
// language = javascript
extern "js" fn log_office_preview_failure(
  name : String,
  detail : String,
) -> Unit =
  #|(name, detail) => {
  #|  if (typeof window === "object" && typeof console === "object" && console !== null && typeof console.error === "function") {
  #|    console.error("[office-viewer] preview failed:", name, detail);
  #|  }
  #|}

///|
/// Decode one Host office payload and hand it to the same reader/layout
/// pipeline used by the standalone viewer. Parsing errors become a normal
/// tab read failure so a malformed package cannot leave a stale surface up.
fn render_office_document(
  name : String,
  path : @common.Uri,
  data_base64 : String,
) -> Result[@office_viewer.RenderedDocument, Failure] {
  let bytes = @base64.decode(data_base64) catch {
    _ => {
      log_office_preview_failure(name, "invalid base64 payload")
      return Err(OfficePreviewFailed)
    }
  }
  let rendered = @office_viewer.render_document(name, path.path, bytes)
  match rendered {
    Ok(document) if document.kind == @office_viewer.Excel =>
      Ok({
        ..document,
        surface_html: scope_excel_styles(document.surface_html),
      })
    Ok(document) => Ok(document)
    Err(detail) => {
      log_office_preview_failure(name, detail)
      Err(OfficePreviewFailed)
    }
  }
}

///|
/// Stat the open tabs' files and fold the signatures back as `StatsLoaded`.
/// Best-effort: a failed call is dropped — the next change push retries.
fn stat_files(
  dispatch : @cmd.Emit[Msg],
  owner : @interop.ConversationKey,
  epoch : Int32,
  paths : Array[@common.Uri],
  recheck_diagnostics~ : Bool,
) -> @cmd.Cmd {
  let batches : Map[@interop.ChannelId, Array[String]] = Map([])
  for path in paths {
    if @resource.channel(path) is Some(channel) {
      let batch = batches.get_or_init(channel, () => [])
      if !batch.contains(path.path) {
        batch.push(path.path)
      }
    }
  }
  guard !batches.is_empty() else { return @cmd.none }
  @cmd.batch(
    [
      for channel, paths in batches => {
        @cmd.custom_cmd(scheduler => {
          @js.Promise::from_async(() => {
            // Keep observations ordered within each host. Independent host
            // batches must not let an unavailable remote block local previews.
            // The owner/epoch still fence the requesting frontend context.
            let reply = @interop.bridge_request_in_order(
              channel,
              @commands.fs_stat_files,
              { paths, },
            ) catch {
              _ => return
            }
            let stats : Array[FileStat] = []
            for stat in reply.stats {
              guard @resource.of_path(channel, stat.path) is Some(path) else {
                continue
              }
              stats.push({ path, signature: stat.signature, })
            }
            scheduler.add(
              dispatch(
                StatsLoaded(
                  owner=@interop.Host(owner),
                  epoch~,
                  stats~,
                  recheck_diagnostics=recheck_diagnostics &&
                    channel == owner.channel,
                ),
              ),
            )
          })
          |> ignore
        })
      }
    ],
  )
}

///|
fn cloud_stat_files(
  dispatch : @cmd.Emit[Msg],
  ctx : Ctx,
  session : String,
  epoch : Int32,
  paths : Array[@common.Uri],
  docs : Map[@common.Uri, Doc],
  baseline~ : Bool,
  recheck_diagnostics~ : Bool,
) -> @cmd.Cmd {
  guard ctx.cloud_files is Some(files) else { return @cmd.none }
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      @interop.in_ordered_lane(
        "cloud-file-stats:\{ctx.owner.key()}:\{files.epoch}",
        () => {
          let stats : Array[FileStat] = []
          for path in paths {
            guard ctx.cloud_file_target(path) is Some((scope, relative)) else {
              continue
            }
            // A baseline compares cached representations. A pending initial read or
            // a withheld document has no validator; hashing it cannot refresh it.
            let doc = docs.get(path)
            if baseline &&
              !ctx.preview_files.contains(path) &&
              doc
              is Some(
                {
                  state: TabLoading
                  | TabOversized
                  | TabBinary
                  | TabUnavailable(_),
                  ..
                },
              ) {
              continue
            }
            let signature = @cloud_client.file_signature(
              files.token,
              session,
              relative.0,
              cached?=doc.bind(doc => doc.cloud_signature(ctx.owner)),
              scope~,
            ) catch {
              error => Failed(review_error_text(error, ctx.locale))
            }
            // A 404 before the first successful read belongs to that read. Only a
            // previously observed document can be reported as deleted on disk.
            if signature is Missing &&
              doc is Some({ state: TabLoading | TabReadFailed(_), .. }) {
              continue
            }
            stats.push({ path, signature, })
          }
          scheduler.add(
            dispatch(
              StatsLoaded(owner=ctx.owner, epoch~, stats~, recheck_diagnostics~),
            ),
          )
        },
      )
    })
    |> ignore
  })
}

///|
/// Point the host's watcher at the selected absolute root, or park it
/// (`fs.unwatch`) when the panel no longer needs one. Parking is best-effort,
/// but a rejected watch is surfaced because it means live updates are off.
fn watch_workspace(
  dispatch : @cmd.Emit[Msg],
  channel~ : @interop.ChannelId,
  generation~ : String,
  watched : WatchedPaths?,
) -> @cmd.Cmd {
  if watched is Some(watched) && !@resource.belongs_to(watched.root, channel) {
    return @cmd.none
  }
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      if watched is None {
        ignore(
          @interop.bridge_request_in_order(
            channel,
            @commands.fs_unwatch,
            @protocol.EmptyPayload::NoPayload,
          ) catch {
            _ => return
          },
        )
      } else if watched is Some(watched) {
        ignore(
          @interop.bridge_request_in_order(channel, @commands.fs_watch, {
            path: watched.root.path,
            files: watched.files.map(path => path.0),
            directories: watched.directories.map(path => path.0),
            recursive: Some(watched.recursive),
            generation,
          }) catch {
            error => {
              scheduler.add(
                dispatch(
                  FileWatchFailed(
                    channel=watched.owner.channel,
                    root=watched.root,
                    generation~,
                    message=FileWatchingFailed(@interop.bridge_problem(error)),
                  ),
                ),
              )
              return
            }
          },
        )
      }
    })
    |> ignore
  })
}

///|
test "a cross-host file read settles through its generation-fenced failure" {
  let mut seen : Msg? = None
  let dispatch = @cmd.Emit(message => {
    seen = Some(message)
    @cmd.none
  })
  ignore(
    read_file(
      dispatch,
      @interop.Host({
        channel: @interop.ChannelId::Remote("other"),
        session: "remote-test",
      }),
      0,
      test_file("src/main.mbt"),
      "main.mbt",
      review_generation=7,
      range=None,
    ),
  )
  assert_true(
    seen
    is Some(
      FileFailed(
        owner=@interop.Host(
          { channel: @interop.ChannelId::Remote("other"), .. },
        ),
        epoch=0,
        path~,
        file_link_generation=None,
        review_generation=Some(7),
        message=HostFileOwnerChanged,
      ),
    ) &&
    path == test_file("src/main.mbt"),
  )
}

///|
test "child_path joins entry names onto their parent directory" {
  assert_eq(child_path(@pathx.Relative::root(), "src").0, "src")
  assert_eq(child_path(@pathx.Relative::root(), "moon.mod").0, "moon.mod")
  assert_eq(child_path(Relative("src"), "main.mbt").0, "src/main.mbt")
  assert_eq(child_path(Relative("src/lib"), "util.mbt").0, "src/lib/util.mbt")
}

///|
test "language_id maps known extensions and falls back to plain text" {
  assert_eq(language_id("moon.pkg"), "moonbit-config")
  assert_eq(language_id("moon.mod"), "moonbit-config")
  assert_eq(language_id("main.mbt"), "moonbit")
  assert_eq(language_id("pkg.generated.mbti"), "moonbit")
  assert_eq(language_id("README.mbt.md"), "moonbit")
  assert_eq(language_id("run.mbtx"), "moonbit")
  assert_eq(language_id("bundle.js"), "javascript")
  assert_eq(language_id("config.mjs"), "javascript")
  assert_eq(language_id("main.ts"), "typescript")
  assert_eq(language_id("vite.config.MTS"), "typescript")
  assert_eq(language_id("moon.mod.json"), "json")
  assert_eq(language_id("events.jsonl"), "json")
  assert_eq(language_id("EVENTS.JSONL"), "json")
  assert_eq(language_id("events.jsonl.bak"), "plaintext")
  assert_eq(language_id("site.css"), "css")
  assert_eq(language_id("theme.SCSS"), "scss")
  assert_eq(language_id("vars.less"), "less")
  assert_eq(language_id("index.html"), "html")
  assert_eq(language_id("legacy.htm"), "html")
  assert_eq(language_id("schema.sql"), "sql")
  assert_eq(language_id("Cargo.toml"), "toml")
  assert_eq(language_id("ci.yml"), "yaml")
  assert_eq(language_id("compose.yaml"), "yaml")
  assert_eq(language_id("notmoon.pkg"), "plaintext")
  assert_eq(language_id("notes.txt"), "plaintext")
  assert_eq(language_id("LICENSE"), "plaintext")
}

///|
test "typed directory rows build full relative paths" {
  guard FileEntry::from_reply(
      { name: "src", is_dir: true, },
      @pathx.Relative::root(),
    )
    is Some(entry) else {
    fail("valid directory row was rejected")
  }
  assert_eq(entry.name, "src")
  assert_eq(entry.path.0, "src")
  assert_true(entry.is_dir)
  assert_true(
    FileEntry::from_reply({ name: "", is_dir: false, }, @pathx.Relative::root())
    is None,
  )
}

///|
test "typed file replies map to viewer content" {
  assert_true(
    FileContent::from_reply(
      @protocol.Content(content="hello", absolute="/ws/a.mbt", sig="12:34"),
    )
    is Content(content="hello", sig="12:34"),
  )
  assert_true(FileContent::from_reply(@protocol.Binary) is Binary)
  assert_true(FileContent::from_reply(@protocol.Oversized) is Oversized)
  assert_true(
    FileContent::from_reply(
      @protocol.BinaryContent(
        data_base64="UEsDBA==",
        media_type="application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        sig="1:2",
      ),
    )
    is Office(
      data_base64="UEsDBA==",
      media_type="application/vnd.openxmlformats-officedocument.wordprocessingml.document",
      sig="1:2",
    ),
  )
}

///|
test "raster previews accept only the shared validated image formats" {
  assert_true(
    FileContent::from_reply(
      @protocol.BinaryContent(
        data_base64="iVBORw0KGgo=",
        media_type="image/png",
        sig="image:1",
      ),
    )
    is Raster(url="data:image/png;base64,iVBORw0KGgo=", sig="image:1"),
  )
  assert_true(
    FileContent::from_reply(
      @protocol.BinaryContent(
        data_base64="dGV4dA==",
        media_type="image/png",
        sig="image:2",
      ),
    )
    is Binary,
  )
  assert_true(
    FileContent::from_reply(
      @protocol.BinaryContent(
        data_base64="PHN2Zy8+",
        media_type="image/svg+xml",
        sig="image:3",
      ),
    )
    is Binary,
  )
}
