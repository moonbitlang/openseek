// The worktree launch mode: a fresh conversation in a workspace can run in
// a host-named git worktree instead of the workspace root — its own
// execution environment, bound 1:1 to the conversation. The composer
// carries the mode toggle; the first submit
// creates the worktree and starts the run in one command. Sidebar rows of
// worktree conversations wear a branch glyph, tooltipped with the name
// joined from the registry.

///|
/// One registry row of `worktree.list` / `worktree.changed`, reduced to
/// what the sidebar and file root projection read: the name (the glyph's
/// tooltip), the OpenSeek conversations bound to it, its concrete checkout
/// path, and whether that checkout still exists on disk.
#derive(Eq)
priv struct WorktreeRow {
  name : String
  sessions : Array[String]
  // The host's concrete checkout root, already bound to its device channel.
  path : @common.Uri?
  present : Bool
}

///|
/// One workspace's worktree rows mirror. `generation` is the request token the
/// rows were applied under — the staleness fence is per workspace, so a
/// broadcast for one workspace can never discard another's still-current list
/// reply.
#derive(Eq)
priv struct WorkspaceWorktrees {
  rows : Array[WorktreeRow]
  generation : Int32
}

///|
/// The archive-discard confirmation: the host refused to archive because
/// the conversation's worktree holds uncommitted changes; confirming
/// retries the archive with force. The structured refusal names the worktree
/// and carries a bounded path preview without exposing arbitrary host errors.
#derive(Eq)
priv struct ArchiveConfirm {
  channel : @interop.ChannelId
  session : String
  refusal : @protocol.ArchiveNeedsForceReply
}

///|
fn fetch_worktrees(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  workspace : @common.Uri,
  connection_generation : Int32,
  request_generation : Int32,
) -> @cmd.Cmd {
  guard @resource.belongs_to(workspace, channel) else { return @cmd.none }
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply : @protocol.WorktreesReply = @interop.bridge_request(
        channel,
        @commands.worktree_list,
        { workspace: workspace.path, },
      ) catch {
        error => {
          // The connection banner owns transport loss; BridgeReady reloads
          // the inventory without treating an unavailable registry as empty.
          if @interop.bridge_connection_lost(channel, error) {
            return
          }
          // A failed list is not an empty registry: until a real reply arrives
          // the client cannot safely decide whether a durable conversation is
          // rooted in the project or one of its worktrees.
          scheduler.add(
            dispatch(
              WorktreesFailed(
                workspace~,
                connection_generation~,
                request_generation~,
                message=@interop.bridge_error_text(error),
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          WorktreesLoaded(
            worktree_rows(channel, reply.worktrees),
            workspace~,
            connection_generation~,
            request_generation~,
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
/// The worktree launch mode's first start: create the environment (the
/// host names it), bind the composing conversation, then fire the same
/// `agent.start` a plain submit would — one command, so a create failure
/// settles through the ordinary start-rejection path and restores the
/// draft.
fn start_in_new_worktree(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  payload : @protocol.StartPayload,
  workspace : @common.Uri,
) -> @cmd.Cmd {
  guard @resource.belongs_to(workspace, channel) else { return @cmd.none }
  let session = payload.session
  let submission_id = payload.submission_id.unwrap()
  let device_dispatch = dispatch.map((msg : DeviceMsg) => {
    FromDevice(channel, msg)
  })
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      // The whole chain holds this session's command lane, not just the
      // start: two of these started together would run independent creates,
      // and whichever reply came back first would start its run first.
      @interop.in_ordered_lane(
        @interop.session_command_lane(channel, session),
        () => {
          // The session is the create's idempotency key: a retry after a lost
          // reply gets the same worktree back instead of minting a second one.
          let result : @protocol.WorktreeCreateResult = @interop.bridge_request(
            channel,
            @commands.worktree_create,
            { workspace: workspace.path, session, },
          ) catch {
            _ => {
              // Nothing started: reject the submission so the draft restores.
              scheduler.add(
                device_dispatch(
                  WorktreeSetupFailed(
                    session~,
                    submission_id~,
                    message=match locale {
                      SimplifiedChinese =>
                        "主机无响应，无法创建工作树。请重试或切回本地。"
                      TraditionalChinese =>
                        "主機無回應，無法建立工作樹。請重試或切回本地。"
                      Japanese =>
                        "ホスト無応答のためワークツリーを作成できません。再試行するかローカルへ切替えてください。"
                      English =>
                        "Host unresponsive; worktree not created. Retry or switch to Local."
                      Spanish =>
                        "El host no respondió; no se creó el worktree. Reintenta o cambia a Local."
                    },
                  ),
                ),
              )
              return
            }
          }
          let reply = match result {
            WorktreeCreatedReply(reply) => reply
            WorktreeCreateError(message) => {
              scheduler.add(
                device_dispatch(
                  WorktreeSetupFailed(
                    session~,
                    submission_id~,
                    message=(match locale {
                        SimplifiedChinese => "无法创建工作树："
                        TraditionalChinese => "無法建立工作樹："
                        Japanese =>
                          "ワークツリーを作成できません："
                        English => "Couldn’t create the worktree. "
                        Spanish => "No se pudo crear el worktree. "
                      }) +
                      message,
                  ),
                ),
              )
              return
            }
          }
          // The host generates the name; the reply carries it so the chain
          // knows what to bind.
          guard !reply.name.is_empty() else {
            scheduler.add(
              device_dispatch(
                WorktreeSetupFailed(
                  session~,
                  submission_id~,
                  message=match locale {
                    SimplifiedChinese =>
                      "主机响应不完整，无法创建工作树。请重试或切回本地。"
                    TraditionalChinese =>
                      "主機回覆不完整，無法建立工作樹。請重試或切回本地。"
                    Japanese =>
                      "ホスト応答が不完全なためワークツリーを作成できません。再試行するかローカルへ切替えてください。"
                    English =>
                      "Incomplete host reply; worktree not created. Retry or switch to Local."
                    Spanish =>
                      "Respuesta incompleta del host; no se creó el worktree. Reintenta o cambia a Local."
                  },
                ),
              ),
            )
            return
          }
          // Bind the conversation's local state before the start settles, so
          // the chip and a retried submit both know the environment. The
          // canonical registry list still arrives as `worktree.changed` from
          // the commit seam, and the start itself carries no worktree — the
          // host routes the bound session's cwd through the registry.
          scheduler.add(
            device_dispatch(
              WorktreeCreated(workspace~, name=reply.name, session~),
            ),
          )
          request_agent_start(scheduler, dispatch, channel, payload)
        },
      ) catch {
        // Unreachable: the lane only ever wakes its waiters, never fails
        // them, and the work it runs is `noraise`. The type cannot say so.
        _ => ()
      }
    })
    |> ignore
  })
}

///|
/// The workspace a goal command must create a worktree in before it may be
/// sent, or `None` when it can go straight out.
///
/// A goal is the first thing that pins an unstarted conversation's placement:
/// the host spawns its engine to receive the command, and the goal's own
/// durable card then makes `wants_fresh_worktree` false. Sent straight
/// through, that leaves the engine in the workspace root and silently retires
/// the launch mode before the first prompt ever runs — so the mode has to act
/// here exactly as it does on that first prompt.
fn Conversation::goal_creates_worktree(self : Conversation) -> @common.Uri? {
  guard self.wants_fresh_worktree() else { return None }
  self.project()
}

///|
/// Set (or clear) the standing goal of a conversation whose worktree launch
/// mode has not bound an environment yet: create and bind it first, exactly
/// as the first prompt would, then send the goal into it.
///
/// Sending the goal straight through would spawn this session's engine in the
/// workspace root, and the durable goal card it commits would then make
/// `wants_fresh_worktree` false — so the user's first real prompt would
/// silently run in the main checkout with the launch mode they chose quietly
/// discarded. A goal is not a turn, but it is the first thing that pins the
/// session's placement, so it has to establish the environment too.
fn send_command_in_new_worktree(
  locale : @i18n.Locale,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  workspace : @common.Uri,
  payload : @protocol.SessionCommandPayload,
  id : String,
) -> @cmd.Cmd {
  let session = payload.settings.session
  guard @resource.belongs_to(workspace, channel) else { return @cmd.none }
  let device_dispatch = dispatch.map((msg : DeviceMsg) => {
    FromDevice(channel, msg)
  })
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      // The whole chain holds this session's goal lane, not just the send.
      // Two of these started together would otherwise run independent
      // creates, and whichever reply came back first would send its goal
      // first — so a Clear issued after a Set could be overtaken by it, which
      // is the very inversion the lane exists to prevent.
      @interop.in_ordered_lane(
        @interop.session_command_lane(channel, session),
        () => {
          // The session is the create's idempotency key, exactly as on the start
          // path: a retry after a lost reply gets the same worktree back.
          let result : @protocol.WorktreeCreateResult = @interop.bridge_request(
            channel,
            @commands.worktree_create,
            { workspace: workspace.path, session, },
          ) catch {
            _ => {
              // The goal itself definitely never went out, so its draft comes
              // back either way. What differs is the *worktree*: a create whose
              // reply was lost may well have bound this session host-side, and
              // saying "setup failed" would let the composer offer Local again
              // over a durable binding — after which an ordinary start still
              // runs in that worktree. Say which happened, and let the registry
              // settle the placement (see `Model::checkout_placement`).
              scheduler.add(
                device_dispatch(
                  SessionCommandDelivered(
                    session~,
                    id~,
                    command=payload.command,
                    delivery=@engine_session.Rejected,
                    message=Some(
                      match locale {
                        SimplifiedChinese =>
                          "主机无响应，工作树创建未确认（可能已绑定）；目标未发送。"
                        TraditionalChinese =>
                          "主機無回應，工作樹建立未確認（可能已繫結）；目標未傳送。"
                        Japanese =>
                          "ホスト無応答のためワークツリー作成を確認できません（関連付け済みの可能性あり）。目標は未送信です。"
                        English =>
                          "Host unresponsive; worktree unconfirmed (may already be bound). Goal not sent."
                        Spanish =>
                          "El host no respondió; worktree sin confirmar (pudo asociarse). Objetivo no enviado."
                      },
                    ),
                  ),
                ),
              )
              return
            }
          }
          let reply = match result {
            WorktreeCreatedReply(reply) => reply
            WorktreeCreateError(message) => {
              scheduler.add(
                device_dispatch(
                  SessionCommandDelivered(
                    session~,
                    id~,
                    command=payload.command,
                    delivery=@engine_session.Rejected,
                    message=Some(
                      (match locale {
                        SimplifiedChinese => "无法创建工作树："
                        TraditionalChinese => "無法建立工作樹："
                        Japanese =>
                          "ワークツリーを作成できません："
                        English => "Couldn’t create the worktree. "
                        Spanish => "No se pudo crear el worktree. "
                      }) +
                      message,
                    ),
                  ),
                ),
              )
              return
            }
          }
          guard !reply.name.is_empty() else {
            scheduler.add(
              device_dispatch(
                SessionCommandDelivered(
                  session~,
                  id~,
                  command=payload.command,
                  delivery=@engine_session.Rejected,
                  message=Some(
                    match locale {
                      SimplifiedChinese =>
                        "主机响应不完整，无法创建工作树；目标未发送。"
                      TraditionalChinese =>
                        "主機回覆不完整，無法建立工作樹；目標未傳送。"
                      Japanese =>
                        "ホスト応答が不完全なためワークツリーを作成できません。目標は未送信です。"
                      English =>
                        "Incomplete host reply; worktree not created. Goal not sent."
                      Spanish =>
                        "Respuesta incompleta del host; no se creó el worktree. Objetivo no enviado."
                    },
                  ),
                ),
              ),
            )
            return
          }
          // Bind before the goal settles, so the chip and a retried submit both
          // know the environment. The canonical registry list still arrives as
          // `worktree.changed`; the goal carries no worktree, because the host
          // routes a bound session's cwd through its registry.
          scheduler.add(
            device_dispatch(
              WorktreeCreated(workspace~, name=reply.name, session~),
            ),
          )
          request_session_command(scheduler, dispatch, channel, payload, id)
        },
      ) catch {
        // Unreachable: the lane only ever wakes its waiters, never fails
        // them, and the work it runs is `noraise`. The type cannot say so.
        _ => ()
      }
    })
    |> ignore
  })
}

///|
/// Run the first `!` command of a conversation whose worktree launch mode has
/// not bound an environment yet: create and bind it first, exactly as the
/// first prompt or goal would, then run the command in it. Running it in the
/// workspace root instead would leave output in the conversation that makes
/// `wants_fresh_worktree` false, quietly discarding the launch mode the user
/// chose. A failed setup runs nothing and hands the command back.
fn run_shell_in_new_worktree(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  session : String,
  workspace : @common.Uri,
  id~ : String,
) -> @cmd.Cmd {
  guard @resource.belongs_to(workspace, channel) else { return @cmd.none }
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      // The create holds this session's command lane, like the start and goal
      // chains: two of them started together must not run independent creates.
      // The session is its idempotency key, so a retry after a lost reply gets
      // the same worktree back.
      let created : Result[String, String] = @interop.in_ordered_lane(
        @interop.session_command_lane(channel, session),
        () => {
          match
            @interop.bridge_request(channel, @commands.worktree_create, {
              workspace: workspace.path,
              session,
            }) {
            WorktreeCreatedReply(reply) if !reply.name.is_empty() =>
              Ok(reply.name)
            WorktreeCreatedReply(_) => Err("incomplete reply")
            WorktreeCreateError(message) => Err(message)
          }
        },
      ) catch {
        error => Err(@interop.bridge_error_text(error))
      }
      match created {
        Ok(name) => {
          // Bind before the command runs, so the chip and the next submit
          // both know the environment; the terminal then opens in it.
          scheduler.add(
            dispatch(
              FromDevice(channel, WorktreeCreated(workspace~, name~, session~)),
            ),
          )
          scheduler.add(
            dispatch(
              RunShellCommand(
                channel~,
                session~,
                id~,
                expected_worktree=Some(name),
                attempt=0,
              ),
            ),
          )
        }
        Err(detail) =>
          scheduler.add(
            dispatch(
              ShellNotStarted(
                channel~,
                session~,
                id~,
                message=shell_text(locale, ShellWorktreeFailed) + detail,
              ),
            ),
          )
      }
    })
    |> ignore
  })
}

///|
/// Rebuild a checkout that was deleted outside the app. The host repairs the
/// existing registry entry on its surviving branch, so this restores the
/// conversation's real environment; the canonical rows arrive as
/// `worktree.changed` from the commit seam.
fn repair_worktree_cmd(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  workspace : String,
  session : String,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : @protocol.WorktreeCreateResult = @interop.bridge_request(
        channel,
        @commands.worktree_create,
        { workspace, session, },
      ) catch {
        _ => {
          scheduler.add(
            dispatch(
              WorktreeFailed(
                match locale {
                  SimplifiedChinese =>
                    "主机无响应，无法修复工作树。请重试或归档对话。"
                  TraditionalChinese =>
                    "主機無回應，無法修復工作樹。請重試或歸檔對話。"
                  Japanese =>
                    "ホスト無応答のためワークツリーを修復できません。再試行するかチャットをアーカイブしてください。"
                  English =>
                    "Host unresponsive; worktree not repaired. Retry or archive chat."
                  Spanish =>
                    "El host no respondió; no se reparó el worktree. Reintenta o archiva el chat."
                },
              ),
            ),
          )
          return
        }
      }
      if result is WorktreeCreateError(message) {
        scheduler.add(
          dispatch(
            WorktreeFailed(
              (match locale {
                SimplifiedChinese => "无法修复工作树："
                TraditionalChinese => "無法修復工作樹："
                Japanese => "ワークツリーを修復できません："
                English => "Couldn’t repair the worktree. "
                Spanish => "No se pudo reparar el worktree. "
              }) +
              message,
            ),
          ),
        )
      }
    })
    |> ignore
  })
}

///|
/// Reduce the typed registry rows shared by list replies and the host's
/// post-commit broadcast to what the sidebar reads, dropping blank names
/// and blank session ids a hand-edited registry file could carry.
fn worktree_rows(
  channel : @interop.ChannelId,
  infos : Array[@protocol.WorktreeInfo],
) -> Array[WorktreeRow] {
  [
    for info in infos if !info.name.is_empty() => {
      {
        name: info.name,
        sessions: info.sessions.filter(id => !id.is_empty()),
        path: @resource.of_path(channel, info.path),
        present: info.present,
      }
    }
  ]
}

///|
/// The `worktree.changed` notification: the workspace it belongs to plus its
/// canonical post-commit rows.
fn worktree_changed_msg(
  channel : @interop.ChannelId,
  payload : @protocol.WorktreeChangedPayload,
) -> DeviceMsg? {
  guard @resource.of_path(channel, payload.workspace) is Some(workspace) else {
    return None
  }
  Some(WorktreesChanged(worktree_rows(channel, payload.worktrees), workspace~))
}

///|
/// The registry row for a durable session's worktree, if one binds it.
fn DeviceState::worktree_row(
  self : DeviceState,
  project : @common.Uri,
  session : String,
) -> WorktreeRow? {
  guard self.workspace(project) is Some({ worktrees: Some(group), .. }) else {
    return None
  }
  for row in group.rows {
    if row.sessions.contains(session) {
      return Some(row)
    }
  }
  None
}

///|
/// Reconcile one durable session's stored checkout location with this device's
/// current project/worktree registry. Before a project's rows load, retain an
/// already-known local Worktree binding; once rows are present, their session
/// mapping is authoritative and an absent row means Project.
fn DeviceState::conversation_checkout(
  self : DeviceState,
  project : @common.Uri,
  session : String,
  current : HostCheckout,
) -> HostCheckout {
  if current.store == project &&
    current.location is Worktree(_, _) &&
    !self.is_independent_store(project) &&
    !(self.workspace(project) is Some({ worktrees: Some(_), .. })) {
    return current
  }
  self.registered_checkout(project, session)
}

///|
fn DeviceState::registered_checkout(
  self : DeviceState,
  store : @common.Uri,
  session : String,
) -> HostCheckout {
  let initial = self.initial_checkout(store)
  if initial.location is Project(_) &&
    self.worktree_row(store, session) is Some(row) {
    worktree_checkout(store, row.name)
  } else {
    initial
  }
}

///|
/// A listed session may not have an open conversation yet. The host
/// registry supplies the same location for search, history and open rows.
fn DeviceState::listed_location(
  self : DeviceState,
  store : @common.Uri,
  session : String,
  open : Conversation?,
) -> @workspace_types.Location {
  // A successful create may precede the registry notification. The update
  // handler reconciles the open checkout as each new registry arrives.
  if open is Some(conv) &&
    conv.store() == store &&
    conv.checkout.location is (Worktree(_, _) | Standalone) {
    return conv.checkout.location
  }
  self.registered_checkout(store, session).location
}

///|
/// Resolve every directory fact for a conversation from its stored checkout
/// location and the owning host's current registry. `None` means the registry
/// or bridge has not supplied enough information yet; callers must park
/// path-based work instead of falling back to the project's main checkout.
fn Model::conversation_placement(
  self : Model,
  conv : Conversation,
) -> @interop.CheckoutPlacement? {
  match conv.checkout.location {
    Standalone =>
      match
        self
        .device_state(conv.device)
        .bind(dev => dev.directory_for(conv.session_id)) {
        Some(Available(root)) => Some(@interop.Scratch(root~))
        _ => None
      }
    Project(_) => {
      let root = conv.store()
      guard self.device_state(conv.device) is Some(dev) &&
        dev.workspace(root) is Some({ worktrees: Some(_), .. }) else {
        return None
      }
      Some(@interop.WorkspaceRoot(root~))
    }
    Worktree(_, _) => {
      let project = conv.store()
      // The durable name is not a directory. Wait for the registry row before
      // exposing a live placement so no file or terminal request can combine
      // that name with the project's main checkout.
      guard self.device_state(conv.device) is Some(dev) else { return None }
      guard dev.workspace(project) is Some({ worktrees: Some(_), .. }) else {
        return None
      }
      guard dev.worktree_row(project, conv.session_id) is Some(row) else {
        // The registry is authoritative once loaded. A missing binding means
        // the host unbound this session and the update path will transition
        // the conversation to Project in the same message.
        return None
      }
      if row.present {
        row.path.map(root => @interop.Worktree(project~, name=row.name, root~))
      } else {
        Some(@interop.MissingWorktree(project~, name=row.name))
      }
    }
  }
}

///|
/// The path projection of `conversation_placement`. This method does not own
/// another root; it only keeps path-only call sites from unpacking the enum.
fn Model::conversation_root(self : Model, conv : Conversation) -> @common.Uri? {
  self.conversation_placement(conv).bind(placement => placement.checkout_root())
}

///|
fn DeviceState::with_worktrees(
  self : DeviceState,
  project : @common.Uri,
  rows : Array[WorktreeRow],
  generation~ : Int32,
) -> DeviceState {
  self.map_workspace(project, ws => {
    ..ws,
    worktrees: Some({ rows, generation, }),
  })
}

///|
/// The token one workspace's rows were last applied under; a reply carrying
/// an older token is stale for that workspace alone.
fn DeviceState::worktree_generation(
  self : DeviceState,
  project : @common.Uri,
) -> Int32 {
  self
  .workspace(project)
  .bind(ws => ws.worktrees)
  .map(group => group.generation)
  .unwrap_or(-1)
}

///|
/// Whether the next submit should run the create-then-start chain: the
/// composer chose worktree mode, nothing is bound yet, and the conversation
/// has no durable history. Durable emptiness is the whole test, so a rejected
/// setup attempt leaves it intact: the retry after a failed create must
/// re-enter the chain, never silently fall back to the workspace root.
fn Conversation::wants_fresh_worktree(self : Conversation) -> Bool {
  self.worktree_mode &&
  self.checkout.location is Project(_) &&
  self.messages.is_empty()
}

///|
/// Whether the composer may still choose where this conversation runs.
///
/// Durable emptiness, not `has_begun`: a rejected setup attempt leaves a
/// restored draft behind, and hiding the toggle then would lock the user into
/// retrying the failing create with no way back to Local.
///
/// A command already sent settles it, though — that command *is* the choice
/// being exercised. The start, goal, and `!` chains create the worktree
/// and bind it asynchronously, and neither re-reads the mode when the reply
/// lands, so flipping the chip during that window would not move what is in
/// flight. It would only leave the chip disagreeing with where the
/// conversation is being pinned.
fn Model::can_choose_launch_mode(self : Model, conv : Conversation) -> Bool {
  let root = conv.store()
  guard conv.checkout.location is Project(_) &&
    !(self.device_state(conv.device) is Some(dev) && dev.is_chat_workspace(root)) &&
    conv.messages.is_empty() &&
    conv.run is NoRun(..) &&
    conv.controls.pending is None &&
    conv.shell_commands.is_empty() else {
    return false
  }
  // The registry, not the provisional Project variant, decides whether this
  // session has already become a worktree. A create whose reply was lost can
  // leave the conversation as Project while the host is already bound, and
  // offering Local over that would put the chip at odds with the next start.
  //
  // Only a positive binding closes the choice. An unloaded registry answers
  // `None`, and absence of evidence is not evidence of binding — the mode is
  // a local preference the create path re-reads when it sends, so refusing it
  // before the list arrives would take the choice away for a reason that is
  // only ever "not known yet".
  !(self.device_state(conv.device) is Some(dev) &&
  dev.worktree_row(root, conv.session_id) is Some(_))
}

///|
/// The composer's launch-mode chip: visible while the conversation can
/// still choose (a workspace conversation that has not begun), fixed to
/// the worktree's name once the chain has bound one.
fn Model::worktree_control(
  self : Model,
  conv : Conversation,
) -> @composer.WorktreeControl? {
  guard conv.messages.is_empty() else { return None }
  let choice = match conv.checkout.location {
    Standalone => return None
    Project(_) if self.device_state(conv.device) is Some(dev) &&
      dev.is_chat_workspace(conv.store()) => return None
    Worktree(_, id) => @composer.BoundWorktree(id.0)
    Project(_) if conv.worktree_mode => @composer.FreshWorktree
    Project(_) => @composer.LocalCheckout
  }
  Some({ choice, enabled: self.can_choose_launch_mode(conv), })
}

// Tests for the worktree flow's pure pieces: the notification decoder and
// the update handlers that flag the launch mode, bind the chain's created
// environment, adopt registry rows, and stage removals.

///|
fn worktree_name_for(
  dev : DeviceState,
  project : @common.Uri,
  session : String,
) -> String? {
  location_worktree(dev.listed_location(project, session, None))
}

///|
fn test_worktree_rows() -> Array[WorktreeRow] {
  [{ name: "wt", sessions: ["desktop-wt"], path: None, present: true, }]
}

///|
fn test_archive_refusal(
  worktree~ : String = "wt-1",
  dirty_paths~ : Array[String] = ["desktop/lepus"],
  dirty_path_count~ : Int32 = 1,
) -> @protocol.ArchiveNeedsForceReply {
  { worktree, dirty_paths, dirty_path_count, }
}

///|
test "worktree commit decoder carries the workspace and its rows" {
  let row : Json = {
    "name": "wt",
    "base": "main",
    "sessions": ["s1"],
    "path": "/proj/.worktrees/wt",
    "present": true,
  }
  guard @protocol.Notification::from_wire("worktree.changed", {
      "workspace": "/proj",
      "worktrees": [row],
    })
    is Some(notification) else {
    fail("known notification was rejected")
  }
  guard notification_msg(@interop.ChannelId::Local, notification)
    is Some(FromDevice(_, WorktreesChanged(rows, workspace~))) else {
    fail("expected a worktree change")
  }
  assert_eq(workspace.path, "/proj")
  inspect(rows.length(), content="1")
  inspect(rows[0].name, content="wt")
  assert_eq(rows[0].sessions, ["s1"])
  assert_true(rows[0].path is Some({ path: "/proj/.worktrees/wt", .. }))
  assert_true(rows[0].present)
  // A broadcast without its workspace is structurally unusable.
  assert_true(
    @protocol.Notification::from_wire("worktree.changed", { "worktrees": [] })
    is None,
  )
}

///|
test "the launch mode toggles only before the conversation begins" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_project()
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: project_checkout(workspace),
    })
    .with_dev(dev => dev.with_workspace_settings(workspace, false, generation=1))
  let toggle = fn(m : Model) {
    update(
      dispatch,
      ComposerAction(
        @composer.WorktreeModeToggled(identity=m.composer_input().identity),
      ),
      m,
    )
  }
  let (_, on) = toggle(model)
  assert_true(on.active().worktree_mode)
  // The chip decides only this conversation. The workspace's own default
  // for future chats is a durable setting edited on its settings page, and
  // the chip must not silently rewrite it.
  assert_false(on.default_worktree_mode(Local, workspace))
  // Replaying the same event from the same model is pure.
  let (_, replayed) = toggle(model)
  assert_true(replayed.active().worktree_mode)
  let (_, off) = toggle(on)
  assert_false(off.active().worktree_mode)
  // A begun conversation keeps its environment; the toggle is inert.
  let begun = test_model().replace_conversation({
    ..test_conversation(),
    checkout: project_checkout(workspace),
    messages: [
      { kind: User(content=Content([Text("hi")])), ts: None, sequence: None, },
    ],
  })
  let (_, still) = toggle(begun)
  assert_false(still.active().worktree_mode)
  // A conversation already bound to a worktree has nothing left to choose.
  let bound = test_model().replace_conversation({
    ..test_conversation(),
    checkout: worktree_checkout(workspace, "wt"),
  })
  let (_, still_bound) = toggle(bound)
  assert_false(still_bound.active().worktree_mode)
}

///|
test "new conversations inherit only their workspace's launch default" {
  let dispatch = test_dispatch()
  let preferred = @interop.ChannelId::Local.test_resource("/preferred")
  let other = @interop.ChannelId::Local.test_resource("/other")
  let preferred_model = test_model().with_dev(dev => {
    ..dev
    .with_workspaces([preferred, other])
    .with_workspace_settings(preferred, true, generation=1),
    active_store: Some(preferred),
  })
  let (_, inherited) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "preferred-chat", }),
    preferred_model,
  )
  assert_eq(inherited.active().checkout, project_checkout(preferred))
  assert_true(inherited.active().worktree_mode)
  let other_model = preferred_model.with_dev(dev => {
    ..dev,
    active_store: Some(other),
  })
  let (_, other_chat) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "other-chat", }),
    other_model,
  )
  assert_eq(other_chat.active().checkout, project_checkout(other))
  assert_false(other_chat.active().worktree_mode)
  // The mirror is per device state: the same path on a device this page
  // does not hold answers the safe Local default.
  let remote_workspace = @interop.ChannelId::Remote("device-a").test_resource(
    "/preferred",
  )
  assert_false(
    preferred_model.default_worktree_mode(
      @interop.ChannelId::Remote("device-a"),
      remote_workspace,
    ),
  )
}

///|
test "a repeated rotation keeps an existing conversation's launch choice" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let existing = {
    ..test_conversation(),
    checkout: project_checkout(workspace),
    worktree_mode: false,
  }
  let model = test_model()
    .replace_conversation(existing)
    .with_dev(dev => {
      ..dev
      .with_workspaces([workspace])
      .with_workspace_settings(workspace, true, generation=1),
      active_store: Some(workspace),
    })
  let (_, replayed) = update(
    dispatch,
    SessionRotated({ channel: Local, session: "desktop-test", }),
    model,
  )
  assert_false(replayed.active().worktree_mode)
}

///|
#warnings("-alert_unstable")
test "the launch mode stops being a choice once a placement is in flight" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let composing : Conversation = {
    ..test_conversation(),
    checkout: project_checkout(workspace),
    worktree_mode: true,
  }
  // `worktree.create` is out. The chain read the mode when it was sent and
  // will bind whatever comes back, so a flip now could not move it — it would
  // only leave the chip disagreeing with where the session is being pinned.
  // Neither of these adds a message, which is why durable emptiness alone was
  // not enough to close the window.
  for
    pinned in [
      {
        ..composing,
        controls: {
          ..composing.controls,
          pending: Some({ id: "goal-1", request: Clearing, since: 0, }),
        },
      },
      { ..composing, run: Starting(submission_id="s-1"), },
    ] {
    let pinned_model = test_model().replace_conversation(pinned)
    let (_, kept) = update(
      dispatch,
      ComposerAction(
        @composer.WorktreeModeToggled(
          identity=pinned_model.composer_input().identity,
        ),
      ),
      pinned_model,
    )
    assert_true(kept.active().worktree_mode)
    // And the typed component state says which mode is being established
    // without offering an action that cannot do anything.
    guard test_model().worktree_control(pinned) is Some(control) else {
      fail("expected worktree control state")
    }
    assert_true(control.choice is @composer.FreshWorktree)
    assert_false(control.enabled)
  }
  // Still a choice while nothing is out.
  let composing_model = test_model().replace_conversation(composing)
  let (_, free) = update(
    dispatch,
    ComposerAction(
      @composer.WorktreeModeToggled(
        identity=composing_model.composer_input().identity,
      ),
    ),
    composing_model,
  )
  assert_false(free.active().worktree_mode)
  guard test_model().worktree_control(composing) is Some(offered) else {
    fail("expected worktree control state")
  }
  assert_true(offered.enabled)
}

///|
test "a worktree the registry says is bound closes the choice" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let composing : Conversation = {
    ..test_conversation(),
    checkout: project_checkout(workspace),
    worktree_mode: true,
  }
  // A create whose reply was lost leaves the local binding empty while the
  // host is already bound. Offering Local over that would put the chip at
  // odds with where the next start actually runs.
  let bound = test_model()
    .replace_conversation(composing)
    .replace_device(
      test_model()
      .focused_device()
      .unwrap()
      .with_workspaces([workspace])
      .with_worktrees(
        workspace,
        [
          {
            name: "wt-1",
            sessions: ["desktop-test"],
            path: None,
            present: true,
          },
        ],
        generation=1,
      ),
    )
  assert_false(bound.can_choose_launch_mode(composing))
  let (_, kept) = update(
    dispatch,
    ComposerAction(
      @composer.WorktreeModeToggled(identity=bound.composer_input().identity),
    ),
    bound,
  )
  assert_true(kept.active().worktree_mode)
  // An unloaded registry is not evidence of binding: the mode is a local
  // preference the create path re-reads when it sends.
  assert_true(
    test_model()
    .replace_conversation(composing)
    .can_choose_launch_mode(composing),
  )
}

///|
test "worktree created binds the composing conversation" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: project_checkout(workspace),
      worktree_mode: true,
    })
    .with_dev(dev => {
      dev
      .with_workspaces([workspace])
      .with_workspace_settings(workspace, true, generation=1)
    })
  let (_, bound) = update_dev(
    dispatch,
    WorktreeCreated(workspace~, name="wt-1", session="desktop-test"),
    model,
  )
  assert_true(bound.active().worktree_name() is Some("wt-1"))
  assert_false(bound.active().worktree_mode)
  // Binding one conversation leaves the workspace's own default alone.
  assert_true(bound.default_worktree_mode(Local, workspace))
  // A created notice for an unknown session changes nothing.
  let (_, unknown) = update_dev(
    dispatch,
    WorktreeCreated(workspace~, name="wt-2", session="desktop-else"),
    bound,
  )
  assert_true(unknown.active().worktree_name() is Some("wt-1"))
}

///|
test "local and SSH search rows and reopened conversations keep a missing worktree" {
  for
    channel in [@interop.ChannelId::Local, @interop.ChannelId::Remote("devbox")] {
    let store = channel.test_resource("/Website")
    let dev = empty_device_state(channel)
      .with_workspaces([store])
      .with_worktrees(
        store,
        [{ name: "wt-1", sessions: ["layout"], path: None, present: false, }],
        generation=1,
      )
    let id = @workspace_types.ProjectId(store.path)
    let tree = @workspace_types.Location::Worktree(
      id,
      @workspace_types.WorktreeId("wt-1"),
    )
    assert_eq(dev.listed_location(store, "typo", None), Project(id))
    assert_eq(dev.listed_location(store, "layout", None), tree)
    let conv = {
      ..empty_conversation(channel, "layout", store),
      checkout: dev.conversation_checkout(
        store,
        "layout",
        project_checkout(store),
      ),
    }
    let model = {
      ..test_model(),
      devices: [Device::active(dev)],
      conversations: [conv],
    }
    assert_eq(
      model.conversation_location(Host({ channel, session: "layout", })),
      Some(tree),
    )
    assert_true(
      model.conversation_placement(conv)
      is Some(@interop.MissingWorktree(name="wt-1", ..)),
    )
    assert_true(model.conversation_root(conv) is None)
  }
}

///|
test "a missing checkout stays bound while rebuild and archive remain reachable" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let worktree_root = @interop.ChannelId::Local.test_resource(
    "/proj/.worktrees/wt",
  )
  let bound = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: worktree_checkout(workspace, "wt"),
    })
    .with_dev(dev => {
      dev
      .with_workspaces([workspace])
      .with_worktrees(
        workspace,
        [
          {
            name: "wt",
            sessions: ["desktop-test"],
            path: Some(worktree_root),
            present: true,
          },
        ],
        generation=1,
      )
    })
  assert_true(
    bound.conversation_placement(bound.active())
    is Some(@interop.Worktree(name="wt", ..)),
  )
  // Model the production path with an active changed-file review. Placement
  // health must park host work without replacing this real owner or document.
  let owner : @interop.ConversationKey = {
    channel: @interop.ChannelId::Local,
    session: "desktop-test",
  }
  let review_path = @pathx.Relative("src/reviewed.mbt")
  let review_file = bound.test_file(review_path.0)
  let review_change : @fileeditor.ChangedFile = {
    path: review_path,
    original_path: None,
    index_status: " ",
    worktree_status: "M",
    kind: ChangeModified,
  }
  let review_docs : Map[@common.Uri, @fileeditor.Doc] = Map([])
  review_docs[review_file] = {
    name: "reviewed.mbt",
    state: TabLoaded(content="working", sig="7:1"),
    review: Some({
      generation: 3,
      working_generation: 3,
      baseline: ReviewContent("HEAD"),
      view_mode: ReviewSource,
      selected: review_change,
    }),
    stale: false,
  }
  let review_dock = @dock.open_file(
    bound.dock_state_for(@interop.Host(owner)),
    review_file,
  )
  let bound = {
    ..bound.with_dock_state_for(@interop.Host(owner), review_dock),
    right_panel_open: true,
    file_panel: {
      ..bound.file_panel,
      owner: Some(@interop.Host(owner)),
      docs: review_docs,
      changes: ChangeListReady(
        repository=true,
        files=[review_change],
        refreshing=false,
        refresh_again=false,
      ),
      changes_generation: 2,
      changes_head: Some("head"),
      changes_head_known: true,
      review_generation: 3,
    },
  }
  // The retained row carries `present: false`, whether an external deletion
  // or archive removed the checkout.
  let (_, gone) = update_dev(
    dispatch,
    WorktreesChanged(
      [{ name: "wt", sessions: ["desktop-test"], path: None, present: false, }],
      workspace~,
    ),
    bound,
  )
  assert_true(
    gone.conversation_placement(gone.active())
    is Some(@interop.MissingWorktree(name="wt", ..)),
  )
  assert_true(file_ctx(gone).owner == @interop.Host(owner))
  assert_false(gone.file_panel.review_recovery_pending)
  assert_true(gone.file_panel.placement.is_parked())
  assert_true(
    gone.file_panel.docs.get(review_file)
    is Some(
      {
        review: Some({ generation: 4, baseline: ReviewContent("HEAD"), .. }),
        ..
      },
    ),
  )
  let missing_epoch = gone.file_panel.request_epoch
  // The authoritative present row repairs placement without rerooting the
  // panel through an empty owner; the review remains ready for its fresh
  // Changes snapshot to restart any interrupted side.
  let (_, restored) = update_dev(
    dispatch,
    WorktreesChanged(
      [
        {
          name: "wt",
          sessions: ["desktop-test"],
          path: Some(worktree_root),
          present: true,
        },
      ],
      workspace~,
    ),
    gone,
  )
  assert_true(file_ctx(restored).owner == @interop.Host(owner))
  assert_false(restored.file_panel.review_recovery_pending)
  assert_false(restored.file_panel.placement.is_parked())
  assert_eq(restored.file_panel.request_epoch, missing_epoch)
  assert_true(
    restored.file_panel.docs.get(review_file)
    is Some({ review: Some({ generation: 4, .. }), stale: true, .. }),
  )
  assert_true(
    terminal_ctx(gone).placement
    is Some(@interop.MissingWorktree(name="wt", ..)),
  )
  // Session-list reconstruction does not itself carry the worktree name; the
  // retained registry row still keeps its terminal group away from main.
  let resumed = gone.replace_conversation({
    ..gone.active(),
    checkout: gone
    .dev()
    .conversation_checkout(
      workspace,
      "desktop-test",
      project_checkout(workspace),
    ),
  })
  assert_true(
    terminal_ctx(resumed).placement
    is Some(@interop.MissingWorktree(name="wt", ..)),
  )
  // The binding is NOT dropped: the conversation must never silently read as
  // a plain workspace chat.
  assert_true(gone.active().worktree_name() is Some("wt"))
  // Repair does not mutate optimistically: the registry broadcast is the
  // authority for the restored checkout.
  let (_, repairing) = update(
    dispatch,
    ComposerAction(
      @composer.MissingWorktreeRebuildRequested(
        identity=gone.composer_input().identity,
      ),
    ),
    gone,
  )
  assert_true(
    repairing.conversation_placement(repairing.active())
    is Some(@interop.MissingWorktree(name="wt", ..)),
  )
  assert_true(repairing.active().worktree_name() is Some("wt"))
  // Archive is the other exit. Like every update handler, applying the same
  // message to the same input produces the same model, and the binding stays
  // until the host moves the conversation out of the live list.
  let (_, archiving) = update(
    dispatch,
    ArchiveSession(@interop.ChannelId::Local, "desktop-test"),
    gone,
  )
  let (_, archiving_again) = update(
    dispatch,
    ArchiveSession(@interop.ChannelId::Local, "desktop-test"),
    gone,
  )
  assert_true(
    archiving.conversation_placement(archiving.active())
    is Some(@interop.MissingWorktree(name="wt", ..)),
  )
  assert_eq(
    archiving.dev().sessions_request_generation,
    archiving_again.dev().sessions_request_generation,
  )
  assert_eq(
    archiving.dev().archived_request_generation,
    archiving_again.dev().archived_request_generation,
  )
  // Repair is inert for a healthy conversation, so a stale click cannot
  // rebuild a worktree that is fine.
  let (_, noop) = update(
    dispatch,
    ComposerAction(
      @composer.MissingWorktreeRebuildRequested(
        identity=bound.composer_input().identity,
      ),
    ),
    bound,
  )
  assert_true(noop.active().worktree_name() is Some("wt"))
  assert_true(
    noop.conversation_placement(noop.active())
    is Some(@interop.Worktree(name="wt", ..)),
  )
}

///|
test "a restored workspace conversation waits for placement before using root" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let unresolved = test_model()
    .replace_conversation({
      ..test_conversation()
      // `session.list` reconstructs durable conversations as Project until the
      // corresponding registry identifies a worktree binding.
      ,
      checkout: project_checkout(workspace),
    })
    .with_dev(dev => dev.with_workspaces([workspace]))
  assert_true(unresolved.conversation_placement(unresolved.active()) is None)
  assert_true(terminal_ctx(unresolved).placement is None)
  // Placement is a separate typed fence; preserving the real identity lets
  // open review state survive while every host-backed action remains parked.
  assert_eq(file_ctx(unresolved).owner.session(), "desktop-test")
  let generation = unresolved.dev().worktrees_request_generation
  let (_, retrying) = update(
    dispatch,
    ComposerAction(
      @composer.WorktreePlacementRetried(
        identity=unresolved.composer_input().identity,
      ),
    ),
    unresolved,
  )
  assert_eq(retrying.dev().worktrees_request_generation, generation + 1)
  assert_true(retrying.conversation_placement(retrying.active()) is None)
  let (_, loaded) = update_dev(
    dispatch,
    WorktreesLoaded(
      [],
      workspace~,
      connection_generation=0,
      request_generation=1,
    ),
    unresolved,
  )
  assert_true(
    loaded.conversation_placement(loaded.active())
    is Some(@interop.WorkspaceRoot(..)),
  )
  assert_eq(file_ctx(loaded).owner.session(), "desktop-test")
}

///|
test "a worktree mode submit opens the run like any other" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: project_checkout(workspace),
      worktree_mode: true,
      task: "go",
    })
    .with_dev(dev => {
      dev
      .with_workspaces([workspace])
      .with_worktrees(workspace, [], generation=1)
    })
  let (_, sent) = update(dispatch, Send, model)
  assert_true(sent.active().run is Starting(..))
  inspect(sent.active().task, content="")
  // The mode survives until the chain's create binds a name, so a rejected
  // create (which restores the draft) can retry in the same mode.
  assert_true(sent.active().worktree_mode)
}

///|
test "worktrees loaded respects the request generation fence" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let model = test_model().with_dev(dev => {
    ..dev.with_workspaces([workspace]),
    worktrees_request_generation: 2,
  })
  let (_, applied) = update_dev(
    dispatch,
    WorktreesLoaded(
      test_worktree_rows(),
      workspace~,
      connection_generation=0,
      request_generation=2,
    ),
    model,
  )
  assert_true(
    worktree_name_for(applied.dev(), workspace, "desktop-wt") is Some("wt"),
  )
  let (_, stale) = update_dev(
    dispatch,
    WorktreesLoaded(
      [],
      workspace~,
      connection_generation=0,
      request_generation=1,
    ),
    applied,
  )
  assert_true(
    worktree_name_for(stale.dev(), workspace, "desktop-wt") is Some("wt"),
  )
}

///|
test "a worktree list failure stays unresolved and ignores stale errors" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let unresolved = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: project_checkout(workspace),
    })
    .with_dev(dev => dev.with_workspaces([workspace]))
  let (_, failed) = update_dev(
    dispatch,
    WorktreesFailed(
      workspace~,
      connection_generation=0,
      request_generation=1,
      message="offline",
    ),
    unresolved,
  )
  assert_true(failed.conversation_placement(failed.active()) is None)
  assert_eq(failed.notifications.length(), 1)
  assert_true(failed.notifications[0].message.text(English).contains("offline"))
  let (_, loaded) = update_dev(
    dispatch,
    WorktreesLoaded(
      [],
      workspace~,
      connection_generation=0,
      request_generation=2,
    ),
    failed,
  )
  let (_, stale_failure) = update_dev(
    dispatch,
    WorktreesFailed(
      workspace~,
      connection_generation=0,
      request_generation=1,
      message="late",
    ),
    loaded,
  )
  assert_eq(stale_failure.notifications.length(), 1)
  assert_true(
    stale_failure.conversation_placement(stale_failure.active())
    is Some(@interop.WorkspaceRoot(..)),
  )
}

///|
test "a broadcast for one workspace never fences a sibling's reply" {
  let dispatch = test_dispatch()
  let a = @interop.ChannelId::Local.test_resource("/a")
  let b = @interop.ChannelId::Local.test_resource("/b")
  // One fan-out round (token 1) has replies for /a and /b in flight; /a's
  // broadcast lands between them. /b's still-current reply must apply.
  let model = test_model().with_dev(dev => {
    ..dev.with_workspaces([a, b]),
    worktrees_request_generation: 1,
  })
  let (_, changed) = update_dev(
    dispatch,
    WorktreesChanged(
      [{ name: "wt-a", sessions: ["s-a"], path: None, present: true, }],
      workspace=a,
    ),
    model,
  )
  let (_, both) = update_dev(
    dispatch,
    WorktreesLoaded(
      [{ name: "wt-b", sessions: ["s-b"], path: None, present: true, }],
      workspace=b,
      connection_generation=0,
      request_generation=1,
    ),
    changed,
  )
  assert_true(worktree_name_for(both.dev(), a, "s-a") is Some("wt-a"))
  assert_true(worktree_name_for(both.dev(), b, "s-b") is Some("wt-b"))
  // /a's own in-flight round-1 reply IS fenced by its broadcast.
  let (_, fenced) = update_dev(
    dispatch,
    WorktreesLoaded(
      [],
      workspace=a,
      connection_generation=0,
      request_generation=1,
    ),
    both,
  )
  assert_true(worktree_name_for(fenced.dev(), a, "s-a") is Some("wt-a"))
}

///|
test "detaching a workspace drops its worktrees and rejects stragglers" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let attached = test_model().with_dev(dev => dev.with_workspaces([workspace]))
  let (_, seen) = update_dev(
    dispatch,
    WorktreesChanged(test_worktree_rows(), workspace~),
    attached,
  )
  assert_true(
    worktree_name_for(seen.dev(), workspace, "desktop-wt") is Some("wt"),
  )
  let (_, detached) = update_dev(
    dispatch,
    ProjectsChanged([], chat_root=None),
    seen,
  )
  assert_true(detached.dev().workspaces.is_empty())
  let (_, straggler) = update_dev(
    dispatch,
    WorktreesLoaded(
      test_worktree_rows(),
      workspace~,
      connection_generation=0,
      request_generation=1,
    ),
    detached,
  )
  assert_true(straggler.dev().workspaces.is_empty())
  assert_true(
    worktree_name_for(straggler.dev(), workspace, "desktop-wt") is None,
  )
  let (_, ghost) = update_dev(
    dispatch,
    WorktreesChanged(test_worktree_rows(), workspace~),
    detached,
  )
  assert_true(ghost.dev().workspaces.is_empty())
  assert_true(worktree_name_for(ghost.dev(), workspace, "desktop-wt") is None)
}

///|
test "worktree events wait for workspace adoption and retry reloads projects" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let worktree_root = @interop.ChannelId::Local.test_resource(
    "/proj/.worktrees/wt",
  )
  let rows : Array[WorktreeRow] = [
    {
      name: "wt",
      sessions: ["desktop-test"],
      path: Some(worktree_root),
      present: true,
    },
  ]
  let booting = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: project_checkout(workspace),
    })
    .with_dev(dev => {
      ..dev,
      workspaces: [],
      project_catalog: Some(Err("offline")),
    })
  // Worktree events for an unregistered workspace are ignored before catalog
  // adoption; `adopt_projects` fetches a fresh snapshot once the workspace
  // enters `dev.workspaces`.
  let (_, broadcast) = update_dev(
    dispatch,
    WorktreesChanged(rows, workspace~),
    booting,
  )
  assert_true(broadcast.conversation_placement(broadcast.active()) is None)
  assert_eq(
    broadcast.dev().worktrees_request_generation,
    booting.dev().worktrees_request_generation,
  )
  let (_, failed) = update_dev(
    dispatch,
    WorktreesFailed(
      workspace~,
      connection_generation=0,
      request_generation=1,
      message="offline",
    ),
    booting,
  )
  assert_eq(failed.notifications.length(), 0)
  let (_, loaded_early) = update_dev(
    dispatch,
    WorktreesLoaded(
      rows,
      workspace~,
      connection_generation=0,
      request_generation=1,
    ),
    booting,
  )
  assert_true(
    loaded_early.conversation_placement(loaded_early.active()) is None,
  )
  // Retrying placement while the workspace is missing and the project catalog
  // has not loaded retries `fetch_projects` instead of issuing a worktree read
  // whose reply would be dropped.
  let projects_gen = booting.dev().projects_request_generation
  let worktrees_gen = booting.dev().worktrees_request_generation
  let (_, retried_catalog) = update(
    dispatch,
    ComposerAction(
      @composer.WorktreePlacementRetried(
        identity=booting.composer_input().identity,
      ),
    ),
    booting,
  )
  assert_eq(retried_catalog.dev().projects_request_generation, projects_gen + 1)
  assert_eq(retried_catalog.dev().worktrees_request_generation, worktrees_gen)
  assert_true(retried_catalog.dev().project_catalog is None)
  // Clicking Retry again while `fetch_projects` is already in flight reuses
  // that request instead of invalidating its reply.
  let (_, retried_again) = update(
    dispatch,
    ComposerAction(
      @composer.WorktreePlacementRetried(
        identity=retried_catalog.composer_input().identity,
      ),
    ),
    retried_catalog,
  )
  assert_eq(retried_again.dev().projects_request_generation, projects_gen + 1)
  assert_eq(retried_again.dev().worktrees_request_generation, worktrees_gen)
  // Once `ProjectsLoaded` adopts `workspace`, the fan-out worktree reply
  // resolves placement.
  let (_, adopted) = update_dev(
    dispatch,
    ProjectsLoaded(
      [workspace],
      conversation_workspace=None,
      connection_generation=0,
      request_generation=retried_catalog.dev().projects_request_generation,
      chat_root=None,
    ),
    retried_again,
  )
  assert_eq(adopted.dev().worktrees_request_generation, worktrees_gen + 1)
  let (_, resolved) = update_dev(
    dispatch,
    WorktreesLoaded(
      rows,
      workspace~,
      connection_generation=0,
      request_generation=adopted.dev().worktrees_request_generation,
    ),
    adopted,
  )
  assert_true(
    resolved.conversation_placement(resolved.active())
    is Some(@interop.Worktree(name="wt", ..)),
  )
  // Once the catalog is adopted, retrying placement for an unregistered
  // workspace does not issue either request.
  let unregistered = booting.with_dev(dev => {
    ..dev,
    project_catalog: Some(Ok(())),
  })
  let (_, ignored) = update(
    dispatch,
    ComposerAction(
      @composer.WorktreePlacementRetried(
        identity=unregistered.composer_input().identity,
      ),
    ),
    unregistered,
  )
  assert_eq(
    ignored.dev().projects_request_generation,
    unregistered.dev().projects_request_generation,
  )
  assert_eq(
    ignored.dev().worktrees_request_generation,
    unregistered.dev().worktrees_request_generation,
  )
}

///|
test "adopting a reordered catalog preserves retained workspace mirrors" {
  let dispatch = test_dispatch()
  let kept = @interop.ChannelId::Local.test_resource("/kept")
  let gone = @interop.ChannelId::Local.test_resource("/gone")
  let added = @interop.ChannelId::Local.test_resource("/added")
  let model = test_model().with_dev(dev => {
    dev
    .with_workspaces([gone, kept])
    .with_worktrees(gone, test_worktree_rows(), generation=2)
    .with_workspace_settings(gone, true, generation=2)
    .with_worktrees(kept, test_worktree_rows(), generation=3)
    .with_workspace_settings(
      kept,
      true,
      generation=4,
      checkout_submodules=false,
      submodule_checkout_timeout_seconds=15,
    )
  })
  let (_, adopted) = update_dev(
    dispatch,
    ProjectsChanged([added, kept], chat_root=None),
    model,
  )
  assert_eq(adopted.dev().workspace_uris(), [added, kept])
  guard adopted.dev().workspace(added) is Some(added_ws) &&
    adopted.dev().workspace(kept) is Some(kept_ws) else {
    fail("expected adopted workspaces")
  }
  assert_true(added_ws.worktrees is None)
  assert_true(added_ws.settings is None)
  assert_true(
    kept_ws.worktrees == Some({ rows: test_worktree_rows(), generation: 3, }),
  )
  assert_true(
    kept_ws.settings ==
    Some({
      worktree_mode: true,
      checkout_submodules: false,
      submodule_checkout_timeout_seconds: 15,
      generation: 4,
    }),
  )
  assert_true(adopted.dev().workspace(gone) is None)
}

///|
test "a worktree commit broadcast supersedes lists and unbinds removed names" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let placed = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: worktree_checkout(workspace, "wt"),
      branch: Some("openseek/wt"),
    })
    .with_dev(dev => {
      ..dev
      .with_workspaces([workspace])
      .with_worktrees(workspace, test_worktree_rows(), generation=1),
      worktrees_request_generation: 1,
    })
  // The durable worktree name has no registry row bound to this session, so
  // the conversation has no live checkout yet. Open Quick Open there, giving
  // the broadcast a running search to fence.
  let (_, model) = update(dispatch, QuickOpenOpen(@quick_open.Files), placed)
  assert_eq(model.conversation_root(model.active()), None)
  assert_true(model.quick_open.is_open())
  let changed_msg = WorktreesChanged([], workspace~)
  let (_, repeated) = update_dev(dispatch, changed_msg, model)
  let (_, changed) = update_dev(dispatch, changed_msg, model)
  assert_true(changed.quick_open == repeated.quick_open)
  inspect(changed.dev().worktrees_request_generation, content="2")
  assert_true(worktree_name_for(changed.dev(), workspace, "desktop-wt") is None)
  // The removed worktree's conversation is a plain workspace conversation
  // now — exactly what the host's registry prune did to the mapping — and
  // every placement derived from the dead checkout (the file root and the
  // composer's branch chip) went with it.
  assert_true(changed.active().checkout.location is Project(_))
  assert_true(changed.active().branch is None)
  assert_eq(changed.conversation_root(changed.active()), Some(workspace))
  // A root arrived under the open palette, so the post-message reconciliation
  // restarts its run against the project it can actually search. The package
  // owns what that restart does; the shell owns only that it happens at all.
  assert_true(changed.quick_open.is_open())
  assert_true(changed.quick_open != model.quick_open)
  let (_, stale) = update_dev(
    dispatch,
    WorktreesLoaded(
      test_worktree_rows(),
      workspace~,
      connection_generation=0,
      request_generation=1,
    ),
    changed,
  )
  assert_true(worktree_name_for(stale.dev(), workspace, "desktop-wt") is None)
}

///|
test "a failed worktree setup is an actionable toast and keeps retry eligible" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: project_checkout(workspace),
      worktree_mode: true,
      task: "go",
    })
    .with_dev(dev => {
      dev
      .with_workspaces([workspace])
      .with_workspace_settings(workspace, true, generation=1)
      .with_worktrees(workspace, [], generation=1)
    })
  let worktrees_generation = model.dev().worktrees_request_generation
  let (_, sent) = update(dispatch, Send, model)
  guard sent.active().pending_prompt is Some(entry) else {
    fail("expected the submission to be in flight")
  }
  let message = "Couldn’t create the worktree. Submodules did not finish initializing within 10 seconds. Increase the checkout timeout in Workspace Settings or leave submodules uninitialized."
  let failed = WorktreeSetupFailed(
    session="desktop-test",
    submission_id=entry.submission_id,
    message~,
  )
  // Same input, same model: the setup handler is pure even though its command
  // schedules toast expiry and a placement refresh.
  let (_, repeated) = update_dev(dispatch, failed, sent)
  let (_, rejected) = update_dev(dispatch, failed, sent)
  assert_eq(repeated.active().task, rejected.active().task)
  // The draft came back *and* the submission is no longer in flight: a setup
  // that never reached `agent.start` leaves nothing waiting for a receipt.
  assert_true(repeated.active().pending_prompt is None)
  assert_eq(repeated.notifications.length(), 1)
  assert_eq(repeated.notifications[0].message.text(English), message)
  assert_eq(
    repeated.dev().worktrees_request_generation,
    rejected.dev().worktrees_request_generation,
  )
  // Setup never reached an agent, so the explanation is a toast rather than
  // an agent-style transcript error. The exact prompt returns to the composer.
  assert_eq(rejected.active().task, "go")
  assert_eq(rejected.notifications.length(), 1)
  assert_eq(rejected.notifications[0].message.text(English), message)
  // The next submit re-enters the create-then-start chain instead of silently
  // running in the workspace root.
  assert_true(rejected.active().worktree_mode)
  assert_true(rejected.active().wants_fresh_worktree())
  // Every rejected workspace start refreshes the registry. Besides keeping a
  // failed setup honest, this is how an externally deleted checkout becomes
  // the typed missing state without restarting the app.
  assert_eq(
    rejected.dev().worktrees_request_generation,
    worktrees_generation + 1,
  )
  // And the escape hatch stays open: the toggle still switches the chat back
  // to Local without touching the workspace's own default.
  let (_, switched) = update(
    dispatch,
    ComposerAction(
      @composer.WorktreeModeToggled(identity=rejected.composer_input().identity),
    ),
    rejected,
  )
  assert_false(switched.active().worktree_mode)
  assert_true(switched.default_worktree_mode(Local, workspace))
}

///|
test "a remote removal closes this client's discard dialog" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let other = @interop.ChannelId::Local.test_resource("/other")
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: worktree_checkout(workspace, "wt"),
    })
    .with_dev(dev => {
      dev
      .with_workspaces([workspace, other])
      .with_worktrees(workspace, test_worktree_rows(), generation=1)
    })
  let (_, staged) = update_dev(
    dispatch,
    ArchiveNeedsForce(session="desktop-test", refusal=test_archive_refusal()),
    model,
  )
  assert_true(staged.archive_confirm is Some(_))
  // A broadcast for a registered sibling workspace updates that sibling while
  // leaving this workspace's discard dialog alone…
  let sibling_rows : Array[WorktreeRow] = [
    {
      name: "wt-other",
      sessions: ["other-session"],
      path: None,
      present: true,
    },
  ]
  let (_, unrelated) = update_dev(
    dispatch,
    WorktreesChanged(sibling_rows, workspace=other),
    staged,
  )
  assert_true(
    worktree_name_for(unrelated.dev(), other, "other-session")
    is Some("wt-other"),
  )
  assert_true(unrelated.archive_confirm is Some(_))
  // …but the session's own mapping disappearing (a protocol client explicitly
  // removed it) closes the dialog: its confirm would be stale.
  let (_, swept) = update_dev(
    dispatch,
    WorktreesChanged([], workspace~),
    unrelated,
  )
  assert_true(swept.archive_confirm is None)
  assert_true(swept.active().checkout.location is Project(_))
}

///|
test "every conversation bound to a shared worktree is placed in it" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let shared : WorktreeRow = {
    name: "wt",
    sessions: ["desktop-test", "desktop-else"],
    path: None,
    present: true,
  }
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: worktree_checkout(workspace, "wt"),
    })
    .with_dev(dev => {
      dev
      .with_workspaces([workspace])
      .with_worktrees(workspace, [shared], generation=1)
    })
  assert_true(
    worktree_name_for(model.dev(), workspace, "desktop-test") is Some("wt"),
  )
  assert_true(
    worktree_name_for(model.dev(), workspace, "desktop-else") is Some("wt"),
  )
  // A member leaving the row unbinds that conversation alone.
  let (_, left) = update_dev(
    dispatch,
    WorktreesChanged([{ ..shared, sessions: ["desktop-else"], }], workspace~),
    model,
  )
  assert_true(left.active().checkout.location is Project(_))
  assert_true(
    worktree_name_for(left.dev(), workspace, "desktop-else") is Some("wt"),
  )
}

///|
test "a removed worktree's probes cannot repopulate the composer" {
  let dispatch = test_dispatch()
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let model = test_model()
    .replace_conversation({
      ..test_conversation(),
      checkout: worktree_checkout(workspace, "wt"),
    })
    .with_dev(dev => {
      dev
      .with_workspaces([workspace])
      .with_worktrees(workspace, test_worktree_rows(), generation=1)
    })
  // A branch probe answers, which is also what starts the pull-request lookup:
  // both are now on record, and the second is still in flight.
  let stale_diffstat : DiffStat = {
    added: 12,
    removed: 3,
    files: 2,
    base: Some("origin/main"),
    partial: false,
  }
  let (_, described) = update_dev(
    dispatch,
    branch_reply("feature/x", diffstat=stale_diffstat),
    model,
  )
  assert_true(described.active().branch is Some("feature/x"))
  assert_eq(described.active().diffstat, Some(stale_diffstat))
  assert_true(described.active().pull_request is Some(_))
  // The checkout is removed while a refresh of each is outstanding.
  let (_, swept) = update_dev(
    dispatch,
    WorktreesChanged([], workspace~),
    described,
  )
  assert_true(swept.active().checkout.location is Project(_))
  assert_true(swept.active().branch is None)
  assert_true(swept.active().pull_request is None)
  // Their answers arrive afterwards, describing a directory that is gone. A
  // generation left where it was would take both back.
  let (_, late_branch) = update_dev(dispatch, branch_reply("feature/x"), swept)
  assert_true(late_branch.active().branch is None)
  let (_, late_lookup) = update_dev(
    dispatch,
    pull_request_reply(
      "feature/x",
      generation=1,
      pull_request=test_pull_request(),
    ),
    late_branch,
  )
  assert_true(late_lookup.active().pull_request is None)
  // A reconnect list is equally authoritative. If another client removed the
  // binding during the connection gap, the first fresh empty list must perform
  // the same Git reset and generation fence as the broadcast above.
  let list_reply = WorktreesLoaded(
    [],
    workspace~,
    connection_generation=0,
    request_generation=2,
  )
  let (_, listed) = update_dev(dispatch, list_reply, described)
  let (_, replayed) = update_dev(dispatch, list_reply, described)
  assert_true(listed.active().checkout.location is Project(_))
  assert_true(listed.active().branch is None)
  assert_true(listed.active().diffstat is None)
  assert_true(listed.active().pull_request is None)
  assert_eq(
    listed.active().branch_generation,
    replayed.active().branch_generation,
  )
  assert_eq(
    listed.active().pull_request_generation,
    replayed.active().pull_request_generation,
  )
  let (_, late_branch) = update_dev(dispatch, branch_reply("feature/x"), listed)
  assert_true(late_branch.active().branch is None)
  let (_, late_lookup) = update_dev(
    dispatch,
    pull_request_reply(
      "feature/x",
      generation=1,
      pull_request=test_pull_request(),
    ),
    late_branch,
  )
  assert_true(late_lookup.active().pull_request is None)
}

///|
test "a dirty archive stages the discard dialog and confirm retries forced" {
  let dispatch = test_dispatch()
  // The host's refusal stages the dialog with its own message.
  let (_, staged) = update_dev(
    dispatch,
    ArchiveNeedsForce(
      session="desktop-test",
      refusal=test_archive_refusal(
        dirty_paths=["desktop/lepus", "editor/tokenizer.mbt"],
        dirty_path_count=4,
      ),
    ),
    test_model(),
  )
  guard staged.archive_confirm is Some(confirm) else {
    fail("refusal staged no dialog")
  }
  inspect(confirm.session, content="desktop-test")
  assert_eq(confirm.refusal.worktree, "wt-1")
  assert_eq(confirm.refusal.dirty_paths[0], "desktop/lepus")
  let warning = @composer.WorktreeArchiveDialog::{
    refusal: confirm.refusal,
    conversation_noun: "chat",
    cancel: @cmd.none,
    confirm: @cmd.none,
  }.message()
  assert_true(warning.contains("desktop/lepus"))
  assert_true(warning.contains("and 2 more"))
  // Cancel stands down without any request.
  let (_, cancelled) = update(dispatch, CancelArchiveDiscard, staged)
  assert_true(cancelled.archive_confirm is None)
  // Confirm fires the forced retry (the archive generations advance, as on
  // a plain archive click) and closes the dialog.
  let (_, restaged) = update_dev(
    dispatch,
    ArchiveNeedsForce(session="desktop-test", refusal=test_archive_refusal()),
    cancelled,
  )
  let before = restaged.dev().archived_request_generation
  let (_, confirmed) = update(dispatch, ConfirmArchiveDiscard, restaged)
  assert_true(confirmed.archive_confirm is None)
  assert_eq(confirmed.dev().archived_request_generation, before + 1)
  // Confirming with nothing staged is inert.
  let (_, inert) = update(dispatch, ConfirmArchiveDiscard, confirmed)
  assert_true(inert.archive_confirm is None)
}

///|
test "a start payload keeps launch choices without naming a worktree" {
  // Creation is the binding; the host routes a bound session's cwd through
  // its registry, so the start wire shape has no worktree field to leak.
  let workspace = @interop.ChannelId::Local.test_resource("/proj")
  let payload = start_payload(
    "go",
    Deepseek(V4Pro),
    ThinkingMax,
    "1000",
    "desktop-wt",
    "sub-1",
    workspace~,
    approval=ApprovalReview,
    system_prompt="Custom instructions\n中文",
  )
  // The typed wire shape has no worktree field at all; the workspace hint
  // is the only placement the start carries.
  assert_true(
    payload.to_json() is Object(fields) && fields.get("worktree") is None,
  )
  assert_eq(payload.workspace, "/proj")
  assert_eq(payload.thinking, Some(ThinkingMax))
  assert_eq(payload.approval, Some(ApprovalReview))
  assert_eq(payload.system_prompt, Some("Custom instructions\n中文"))
  let kimi_model = start_payload(
    "go",
    Kimi(K27Code),
    ThinkingMax,
    "1000",
    "desktop-kimi",
    "sub-2",
    workspace~,
    approval=ApprovalAsk,
    system_prompt="",
  )
  assert_true(kimi_model.thinking is None)
  assert_eq(kimi_model.system_prompt, Some(""))
}

///|
/// Re-project every conversation of `channel` in `workspace` onto `dev`'s
/// worktree registry. A conversation whose worktree disappeared falls back to
/// the project: the checkout is gone, so every placement derived from it goes
/// too. `forget_git` retires probes already in flight for the removed
/// checkout; the enum transition simultaneously makes every file, LSP,
/// terminal and launcher root re-project to the project.
fn Model::rebind_project_conversations(
  self : Model,
  channel : @interop.ChannelId,
  workspace : @common.Uri,
  dev : DeviceState,
  fence~ : Int32,
) -> Array[Conversation] {
  self.conversations.map(conv => {
    guard conv.device == channel && conv.project() == Some(workspace) else {
      return conv
    }
    let checkout = dev.conversation_checkout(
      workspace,
      conv.session_id,
      conv.checkout,
    )
    if conv.checkout.location is Worktree(_, _) &&
      checkout.location is Project(_) {
      { ..conv.forget_git(fence~), checkout, }
    } else {
      { ..conv, checkout, }
    }
  })
}
