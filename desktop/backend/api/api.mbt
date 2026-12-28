// The native endpoint catalog behind both Desktop transports. Each entry
// pairs one typed command descriptor with its typed operation once; Proton
// binds the captured types directly, while remote JSON-RPC invokes the JSON
// closure retained by the same endpoint.

///|
/// Everything the methods operate on: the app-lifetime engine actor and its
/// request-side manager (one serve process per conversation), the host-op
/// state (LSP pool and updates), and the notification hub. One per host
/// process; each transport connection supplies its own `HostConnection` when
/// dispatching filesystem watch methods.
struct ApiState {
  connectors : @connectors.Service
  engine : @engine.EngineActor
  schedules : @engine.Schedules
  manager : @engine.EngineManager
  host : @host.HostState
  hub : Hub
  // The host's relay sign-in state, shared with the relay actor.
  auth : @auth.AuthStore
  // Host-owned ChatGPT Plus/Pro OAuth PKCE login and live model catalog controller.
  openai_auth : OpenAIOAuthController
  // Installed package version read from Proton's generated package manifest.
  app_version : String
  // A development build's console entry URL (`internal/remote` serves the
  // frontend on loopback for the system browser); a release build has none.
  console_url : String?
  // The server through which the agents this backend runs call tools their
  // host contributes; none when the host offers no tools. The engine actor
  // grants every engine it starts access to it, and `start_services` serves
  // it.
  host_mcp : @mcp.Server?
  cloud_clients : Map[String, CloudMcpClient]
  cloud_browser : ((String) -> @mcp.Tool)?
  messages : @session_messages.Service
  actions_monitor : @actions_monitor.ActionsMonitor
  // Called for every finished run, alongside the notification fan-out — the
  // desktop posts its system notification here.
  on_finished : ((@protocol.FinishedPayload) -> Unit)?
}

///|
/// `engine` is the engine executable; `executable` is the host's own
/// binary, which self-update uses to locate the running .app bundle (absent
/// or non-bundle layouts only lose the in-app install, never the
/// announcement).
pub fn ApiState::ApiState(
  engine~ : String,
  runtime_dir? : @pathx.Path,
  executable? : String,
  auth? : @auth.AuthStore,
  app_version~ : String = "development",
  console_url? : String,
  resources~ : @host.HostResources = @host.HostResources::from_path(),
  host_mcp? : @mcp.Server,
  cloud_browser? : (String) -> @mcp.Tool,
  on_finished? : (@protocol.FinishedPayload) -> Unit,
) -> ApiState {
  new_api_state(
    engine~,
    runtime_dir?,
    executable?,
    auth?,
    app_version~,
    console_url?,
    resources~,
    host_mcp?,
    cloud_browser?,
    on_finished?,
  )
}

///|
fn new_api_state(
  engine~ : String,
  runtime_dir? : @pathx.Path,
  executable? : String,
  auth? : @auth.AuthStore,
  app_version~ : String = "development",
  console_url? : String,
  resources~ : @host.HostResources = @host.HostResources::from_path(),
  host_mcp? : @mcp.Server,
  cloud_browser? : (String) -> @mcp.Tool,
  on_finished? : (@protocol.FinishedPayload) -> Unit,
  workspaces? : @workspaces.Registry,
  global_skills_dir? : @pathx.Path,
  bundled_resources~ : @bundled_resources.Resources = @bundled_resources.default,
) -> ApiState {
  let auth_store = match auth {
    Some(store) => store
    None => @auth.AuthStore::empty()
  }
  let engine_actor = @engine.new_engine_actor(
    engine,
    runtime_dir?,
    host_mcp?,
    global_skills_dir?,
    bundled_resources~,
    workspaces?,
    moonbit=resources.moonbit,
    skills_dir?=resources.skills,
    account_session=() => {
      match (auth_store.session_server(), auth_store.account()) {
        (Some(server_url), Some(account)) =>
          Some({ server_url, token: account.token, })
        _ => None
      }
    },
  )
  {
    connectors: @connectors.create(resources.skills),
    engine: engine_actor,
    manager: engine_actor.manager(),
    schedules: Schedules(engine_actor.manager(), runtime_dir),
    host: @host.new_host_state(
      engine,
      runtime_dir?,
      executable?,
      app_version~,
      resources~,
      global_skills_dir?,
      bundled_resources~,
    ),
    hub: Hub(),
    auth: auth_store,
    openai_auth: OpenAIOAuthController::new(),
    app_version,
    console_url,
    host_mcp,
    cloud_browser,
    cloud_clients: Map([]),
    messages: Service(),
    actions_monitor: ActionsMonitor(
      workspaces=engine_actor.manager().workspaces(),
    ),
    on_finished,
  }
}

///|
/// The sign-in store used by the relay actor running beside this dispatcher.
pub fn ApiState::auth_store(self : ApiState) -> @auth.AuthStore {
  self.auth
}

///|
/// The engine event sink: fan out to every subscriber, and hand finished
/// runs to the notification hook.
fn ApiState::sink(self : ApiState) -> @engine.EventSink {
  self.hub.sink(on_finished=payload => {
    if self.hub.active_starts.get(payload.run_id) is Some(run) {
      self.messages.detach(run.session)
    }
    if self.on_finished is Some(notify) {
      notify(payload)
    }
  })
}

///|
/// Register a transport-owned inbox for future notifications. Publication
/// maps and offers directly to that inbox without suspending. Overflow pauses
/// this subscription and invokes `on_lag`; the transport must reconnect or
/// resume at its resync boundary. Close the handle when the transport exits.
pub fn[T] ApiState::subscribe(
  self : ApiState,
  inbox : @async.Queue[T],
  map~ : (@protocol.Notification) -> T?,
  on_lag~ : (@broadcast.Subscription[@protocol.Notification]) -> Unit,
) -> @broadcast.Subscription[@protocol.Notification] {
  self.hub.subscribe(inbox, map~, on_lag~)
}

///|
/// What a client that joins now must already know: the runs in flight and
/// the standing approvals, as `agent.runs` answers it. It does not suspend, so
/// reading it right after `subscribe` misses and repeats nothing.
pub fn ApiState::runs(self : ApiState) -> @protocol.RunsReply {
  self.hub.runs()
}

///|
/// Publish one notification to every subscriber — shared host pumps such as
/// `lsp.diagnostics` go through here. Connection-owned `fs.changed` events
/// bypass the hub and return only to their owning connection.
pub fn ApiState::publish(
  self : ApiState,
  notification : @protocol.Notification,
) -> Unit {
  self.hub.publish(notification)
}

///|
/// The commands shared by the embedded page and remote WebSocket. A generic
/// Endpoint constructor checks each payload/reply pair, then erases those
/// types only inside the two transport closures it creates.
/// Share progress returns to this catalog's connection, never the shared hub.
pub fn endpoints(
  state : ApiState,
  connection : @host.HostConnection,
  local_share~ : Bool = false,
  local_feedback~ : Bool = false,
  local_browser~ : Bool = false,
  on_share_progress~ : async (@protocol.SessionShareProgress) -> Unit = _ => (),
) -> Array[@endpoint.Endpoint] {
  let endpoints = [
    @endpoint.Endpoint(@commands.session_import, payload => {
      Success(
        @engine.import_session(
          state.manager,
          payload,
          on_created=created => {
            publish_session_changed(
              state,
              "created",
              created,
              payload.workspace,
            )
          },
          on_worktree_changed=(workspace, worktrees) => {
            publish_worktree_changed(state, workspace, worktrees)
          },
        ),
      ) catch {
        error => Failed(error.to_string())
      }
    }),
    Endpoint(@commands.fs_share_file, payload => {
      state.share_file(payload, local_account=local_share)
    }),
    Endpoint(@commands.session_share, payload => {
      state.share_conversation(
        payload,
        local_account=local_share,
        on_share_progress~,
      )
    }),
    Endpoint(@commands.agent_start, payload => {
      @engine.start_run(state.sink(), state.manager, payload)
    }),
    @endpoint.Endpoint::sync(@commands.agent_cancel, payload => {
      @engine.cancel_run(state.manager, payload)
    }),
    Endpoint(@commands.agent_steer, payload => {
      @engine.steer_run(state.manager, payload)
    }),
    Endpoint(@commands.agent_queue, payload => {
      @engine.queue_run(state.manager, payload)
    }),
    Endpoint(@commands.agent_command, payload => {
      @engine.session_command(state.sink(), state.manager, payload)
    }),
    Endpoint(@commands.jobs_list, payload => {
      @engine.list_jobs(state.manager, payload)
    }),
    Endpoint(@commands.jobs_read, payload => {
      @engine.read_job(state.manager, payload)
    }),
    Endpoint(@commands.jobs_stop, payload => {
      @engine.stop_job(state.manager, payload)
    }),
    Endpoint(@commands.cloud_mcp, payload => state.cloud_mcp(payload)),
    @endpoint.Endpoint::sync(@commands.user_questions_list, _ => {
      state.hub.questions.snapshot()
    }),
    @endpoint.Endpoint::sync(@commands.user_questions_answer, payload => {
      state.hub.questions.answer(payload)
      let snapshot = state.hub.questions.snapshot()
      state.publish(UserQuestions(snapshot))
      snapshot
    }),
    // Synchronous like cancel: it hands one line to the engine's writer and
    // reports whether there was still a question to answer. Nothing here waits
    // on the engine — what the decision releases is reported by the run's own
    // events.
    @endpoint.Endpoint::sync(@commands.agent_approval, payload => {
      if payload.run_id is None {
        return {
          delivered: state.answer_session_message(payload.id, payload.allow),
        }
      }
      state.hub.answer_approval(payload, payload => {
        @engine.approve_run(state.manager, payload)
      })
    }),
    @endpoint.Endpoint::sync(@commands.agent_runs, payload => {
      state.hub.runs(known?=payload.known)
    }),
    Endpoint(@commands.conversation_workspace, payload => {
      @engine.conversation_workspace(state.manager, payload)
    }),
    Endpoint(@commands.session_list, _ => @engine.list_sessions(state.manager)),
    Endpoint(@commands.session_snapshot, payload => {
      let files = state.capture_conversation(payload)
      { html: files.html, json: files.json, }
    }),
    Endpoint(@commands.session_load, payload => {
      @engine.load_session(state.manager, payload)
    }),
    Endpoint(@commands.session_load_archived, payload => {
      @engine.load_archived_session(state.manager, payload)
    }),
    Endpoint(@commands.session_list_archived, _ => {
      @engine.archived_sessions(state.manager)
    }),
    Endpoint(@commands.session_archive, payload => {
      let session = payload.canonical_session()
      // The callback runs inside the rename's cancellation shield. Every
      // other client learns the canonical id before any cancellable list
      // reply, so a cancelled requester cannot suppress invalidation. The
      // worktree callback publishes the retained placement with
      // `present: false` before the archived identity becomes visible.
      @engine.archive_session(
        state.manager,
        session,
        (moved, workspace) => {
          publish_session_changed(state, "archived", moved, workspace)
        },
        force=payload.force is Some(true),
        on_worktree_changed=(workspace, worktrees) => {
          publish_worktree_changed(state, workspace, worktrees)
        },
      )
    }),
    Endpoint(@commands.session_edit, payload => {
      @engine.edit_session(
        state.manager,
        payload,
        start=start => {
          if !payload.attachment_paths.is_empty() {
            ignore(
              @files.stage_attachments(
                {
                  session: start.session,
                  workspace: payload.workspace,
                  source_root: payload.workspace,
                  paths: payload.attachment_paths,
                },
                workspaces=state.manager.workspaces(),
              ),
            )
          }
          ignore(@engine.start_run(state.sink(), state.manager, start))
        },
        on_created=created => {
          publish_session_changed(state, "created", created, payload.workspace)
        },
        on_deleted=(deleted, workspace) => {
          publish_session_changed(state, "deleted", deleted, workspace)
        },
        on_worktree_changed=(workspace, worktrees) => {
          publish_worktree_changed(state, workspace, worktrees)
        },
      )
    }),
    Endpoint(@commands.session_fork, payload => {
      @engine.fork_session(
        state.manager,
        payload,
        on_created=created => {
          publish_session_changed(state, "created", created, payload.workspace)
        },
        on_worktree_changed=(workspace, worktrees) => {
          publish_worktree_changed(state, workspace, worktrees)
        },
      )
    }),
    Endpoint(@commands.session_artifacts_list, payload => {
      @session_store.list_artifacts(
        payload.session,
        workspaces=state.manager.workspaces(),
      )
    }),
    Endpoint(@commands.session_artifacts_remove, payload => {
      state.save_session_artifacts(payload.session, artifacts => {
        artifacts.without(payload.artifact)
      })
    }),
    Endpoint(@commands.session_rename, payload => {
      @engine.rename_session(state.manager, payload)
      publish_session_changed(
        state,
        "renamed",
        payload.session.trim().to_owned(),
        payload.workspace.trim().to_owned(),
      )
      Acknowledged
    }),
    Endpoint(@commands.session_unarchive, payload => {
      let session = payload.canonical_session()
      @engine.unarchive_session(state.manager, session, (moved, workspace) => {
        publish_session_changed(state, "unarchived", moved, workspace)
      })
    }),
    Endpoint(@commands.session_delete_archived, payload => {
      let session = payload.canonical_session()
      @engine.delete_archived_session(
        state.manager,
        session,
        payload.workspace,
        (deleted, workspace) => {
          publish_session_changed(state, "deleted", deleted, workspace)
        },
        on_worktree_changed=(workspace, worktrees) => {
          publish_worktree_changed(state, workspace, worktrees)
        },
      )
    }),
    Endpoint(@commands.session_delete_check, payload => {
      @engine.delete_session_check(
        state.manager,
        payload.session,
        payload.workspace,
      )
    }),
    Endpoint(@commands.session_delete, payload => {
      @engine.delete_session(
        state.manager,
        payload.session,
        payload.workspace,
        (deleted, workspace) => {
          publish_session_changed(state, "deleted", deleted, workspace)
        },
        worktree?=payload.worktree,
        force=payload.force is Some(true),
        on_worktree_changed=(workspace, worktrees) => {
          publish_worktree_changed(state, workspace, worktrees)
        },
      )
    }),
    Endpoint(@commands.schedules_list, _ => state.schedules.list()),
    Endpoint(@commands.schedules_save, payload => state.schedules.save(payload)),
    Endpoint(@commands.schedules_action, payload => {
      state.schedules.action(payload)
    }),
    Endpoint(@commands.settings_get, _ => @engine.settings_status(state.manager)),
    Endpoint(@commands.settings_test, payload => {
      @engine.test_api_connection(state.manager, payload)
    }),
    Endpoint(@commands.settings_balance, _ => @engine.api_balance(state.manager)),
    @endpoint.Endpoint::sync(@commands.app_info, _ => {
      version: state.app_version,
      console_url: state.console_url,
    }),
    Endpoint(@commands.settings_set, payload => {
      // The store commit and its broadcast are one finite cancellation-
      // shielded linearization point. `update_settings` invokes the callback
      // while its manager-owned lock is still held, preserving revision order
      // across concurrent clients even if the requester disconnects.
      @async.protect_from_cancel(() => {
        let status = @engine.update_settings(
          state.manager,
          payload.to_patch(),
          expected_revision?=payload.expected_revision,
          followup_behavior?=payload.followup_behavior,
          prompt_source?=payload.prompt_source,
          custom_prompt?=payload.custom_prompt,
          models?=payload.models,
          // Every client renders these settings; clients that did not ask
          // must learn about the committed revision too.
          on_committed=status => state.hub.publish(SettingsChanged(status)),
        )
        status
      })
    }),
    Endpoint(@commands.github_import, request => {
      let chat_root = Some(@host.chat_workspace_root())
      state.manager
      .workspaces()
      .github_import(request, (workspaces, id, repo) => {
        let names = Map([])
        names[id] = repo
        state.hub.publish(WorkspaceChanged({ workspaces, chat_root, names, }))
      })
    }),
    Endpoint(@commands.workspace_list, _ => {
      let chat_root = Some(@host.chat_workspace_root())
      // An unreadable registry travels inside the reply, like an attach
      // refusal: the page then shows why it has no workspaces instead of an
      // empty list it would take for a fresh install.
      let reply = @engine.list_workspaces(state.manager) catch {
        @workspaces.WorkspaceError(message) => WorkspaceError(message)
        @pathx.UnsupportedResourcePath as error => WorkspaceError("\{error}")
        error => raise error
      }
      match reply {
        Workspaces(paths, missing~, names~, conversation_workspace~, ..) =>
          Workspaces(
            paths,
            missing~,
            names~,
            chat_root~,
            conversation_workspace~,
          )
        WorkspaceError(message) => WorkspaceError(message)
      }
    }),
    Endpoint(@commands.workspace_add, payload => {
      // A refusal travels inside the reply: the local bridge would flatten
      // a raised error to "op ext:openseek/workspace.add failed".
      let chat_root = Some(@host.chat_workspace_root())
      @engine.attach_workspace(state.manager, payload.path, workspaces => {
        state.hub.publish(
          WorkspaceChanged({ workspaces, chat_root, names: {}, }),
        )
      }) catch {
        @engine.EngineError(message) => WorkspaceError(message)
        @workspaces.WorkspaceError(message) => WorkspaceError(message)
        @pathx.UnsupportedResourcePath as error => WorkspaceError("\{error}")
        error => raise error
      }
    }),
    Endpoint(@commands.workspace_remove, payload => {
      let chat_root = Some(@host.chat_workspace_root())
      @engine.detach_workspace(state.manager, payload.path, workspaces => {
        state.hub.publish(
          WorkspaceChanged({ workspaces, chat_root, names: {}, }),
        )
      }) catch {
        @engine.EngineError(message) => WorkspaceError(message)
        @workspaces.WorkspaceError(message) => WorkspaceError(message)
        @pathx.UnsupportedResourcePath as error => WorkspaceError("\{error}")
        error => raise error
      }
    }),
    Endpoint(@commands.workspace_reorder, payload => {
      let chat_root = Some(@host.chat_workspace_root())
      @engine.reorder_workspaces(state.manager, payload.paths, workspaces => {
        state.hub.publish(
          WorkspaceChanged({ workspaces, chat_root, names: {}, }),
        )
      }) catch {
        @engine.EngineError(message) => WorkspaceError(message)
        @workspaces.WorkspaceError(message) => WorkspaceError(message)
        @pathx.UnsupportedResourcePath as error => WorkspaceError("\{error}")
        error => raise error
      }
    }),
    Endpoint(@commands.workspace_settings_get, payload => {
      state.manager.workspaces().settings(payload.workspace)
    }),
    Endpoint(@commands.workspace_settings_set, payload => {
      // The store commit and its broadcast are one shielded linearization
      // point inside the engine, the `workspace.add` pattern.
      let worktree_mode = payload.worktree_mode
      let checkout_submodules = payload.checkout_submodules
      let submodule_checkout_timeout_seconds = payload.submodule_checkout_timeout_seconds
      state.manager
      .workspaces()
      .update_settings(
        payload.workspace,
        settings => state.hub.publish(WorkspaceSettingsChanged(settings)),
        worktree_mode?,
        checkout_submodules?,
        submodule_checkout_timeout_seconds?,
      )
    }),
    Endpoint(@commands.worktree_list, payload => {
      @worktree.list(
        @pathx.Absolute::parse_resource_path(payload.workspace),
        workspaces=state.manager.workspaces(),
      )
    }),
    Endpoint(@commands.worktree_create, payload => {
      let owner = @worktree.WorktreeOwner::openseek(payload.session)
      let reply = @worktree.create(
        state.manager.worktree_host(),
        @pathx.Absolute::parse_resource_path(payload.workspace),
        owner,
        worktrees => {
          publish_worktree_changed(state, payload.workspace, worktrees)
        },
      ) catch {
        @worktree.WorktreeError::WorktreeError(message) =>
          return WorktreeCreateError(message)
        @engine.EngineError(message) => return WorktreeCreateError(message)
        @pathx.UnsupportedResourcePath as error =>
          return WorktreeCreateError("\{error}")
        error => raise error
      }
      WorktreeCreatedReply(reply)
    }),
    Endpoint(@commands.worktree_remove, payload => {
      @worktree.remove(
        state.manager.worktree_host(),
        @pathx.Absolute::parse_resource_path(payload.workspace),
        payload.name,
        payload.force is Some(true),
        worktrees => {
          publish_worktree_changed(state, payload.workspace, worktrees)
        },
      )
    }),
    Endpoint(@commands.connectors_list, _ => state.connectors.list()),
    Endpoint(@commands.connectors_connect, payload => {
      state.connectors.action("connect", payload)
    }),
    Endpoint(@commands.connectors_poll, payload => {
      state.connectors.action("poll", payload)
    }),
    Endpoint(@commands.connectors_cancel, payload => {
      state.connectors.action("cancel", payload)
    }),
    Endpoint(@commands.connectors_disconnect, payload => {
      state.connectors.action("disconnect", payload)
    }),
    Endpoint(@commands.auth_status, _ => auth_status(state)),
    Endpoint(@commands.auth_connect, _ => auth_connect(state)),
    Endpoint(@commands.auth_disconnect, _ => auth_disconnect(state)),
    Endpoint(@commands.auth_cancel, _ => auth_cancel(state)),
    Endpoint(@commands.openai_auth_status, _ => {
      openai_auth_status_payload(state, fetch_if_missing=true)
    }),
    Endpoint(@commands.openai_auth_login_start, _ => {
      openai_auth_login_start(state, local_browser~)
    }),
    Endpoint(@commands.openai_auth_login_submit_callback, payload => {
      openai_auth_login_submit_callback(state, payload)
    }),
    Endpoint(@commands.openai_auth_login_cancel, _ => {
      openai_auth_login_cancel(state)
    }),
    Endpoint(@commands.openai_auth_logout, _ => openai_auth_logout(state)),
    Endpoint(@commands.openai_auth_models_refresh, _ => {
      openai_auth_models_refresh(state)
    }),
    Endpoint(@commands.remote_access_set, payload => {
      remote_access_set(state, payload)
    }),
  ]
  for
    endpoint in @host.endpoints(state.host, connection, state.manager, () => {
      state.publish(SkillsChanged)
    }) {
    endpoints.push(endpoint)
  }
  if local_share {
    endpoints.push(
      Endpoint(@commands.auth_delete_account, payload => {
        auth_delete_account(state, payload)
      }),
    )
  }
  if local_feedback {
    endpoints.push(
      Endpoint(@commands.session_feedback, payload => {
        state.submit_feedback(payload)
      }),
    )
  }
  endpoints
}

///|
test "remote endpoint catalog has one entry per command name" {
  let state = ApiState::ApiState(engine="unused")
  let connection = @host.HostConnection()
  let names : Array[String] = []
  for endpoint in endpoints(state, connection) {
    let name = endpoint.name()
    if names.contains(name) {
      fail("duplicate endpoint: " + name)
    }
    names.push(name)
  }
  assert_false(names.is_empty())
  // Window-local commands stay out of the shared/remote endpoint catalog.
  assert_false(names.contains("host.connect"))
  assert_false(names.contains("shell.open_external"))
}

///|
/// Tell every client a conversation moved between stores or was permanently
/// deleted, so clients that did not ask re-read both lists and drop stale
/// state for the named record.
fn publish_session_changed(
  state : ApiState,
  change : String,
  session : String,
  workspace : String,
) -> Unit {
  if change == "archived" || change == "deleted" {
    state.actions_monitor.stop_session(session~)
  }
  state.hub.publish(SessionChanged({ change, session, workspace, }))
}

///|
/// Tell every client a workspace's worktree list changed, so sidebars
/// re-join their name chips and pickers refresh — the `workspace.changed`
/// pattern, keyed by the workspace the list belongs to.
fn publish_worktree_changed(
  state : ApiState,
  workspace : String,
  worktrees : Array[@protocol.WorktreeInfo],
) -> Unit {
  state.hub.publish(
    WorktreeChanged({ workspace: workspace.trim().to_owned(), worktrees, }),
  )
}

///|
async fn ApiState::run_schedules(self : ApiState) -> Unit {
  let chat_root = Some(@host.chat_workspace_root())
  self.schedules.run(
    sink=self.sink(),
    on_workspaces=workspaces => {
      self.hub.publish(WorkspaceChanged({ workspaces, chat_root, names: {}, }))
    },
    on_run_changed=run => {
      publish_session_changed(self, "created", run.session, run.workspace)
    },
  )
}

///|
const ShareMultipartArtifactCap : Int32 = 20 * 1024 * 1024 - 512 * 1024

///|
async fn ApiState::capture_conversation(
  self : ApiState,
  source : @protocol.SessionExportPayload,
  include_artifacts~ : Bool = true,
  max_multipart_bytes? : Int32,
) -> @engine.ConversationExport {
  let (shell, bundle) = self.host_state().viz_assets().read()
  @engine.ConversationExport::capture(
    self.manager(),
    source,
    shell,
    bundle,
    include_artifacts~,
    max_multipart_bytes?,
  )
}
