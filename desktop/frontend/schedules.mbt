///|
#derive(Eq)
priv struct ScheduleForm {
  id : String?
  name : String
  workspace : String?
  task : String
  model : String
  once : Bool
  once_at : Int64?
  minutes : String
  timeout : String
}

///|
fn ScheduleForm::empty() -> ScheduleForm {
  {
    id: None,
    name: "",
    workspace: None,
    task: "",
    model: "",
    once: false,
    once_at: None,
    minutes: "30",
    timeout: "30",
  }
}

///|
/// The schedules request a page is waiting on. A change (save or action)
/// supersedes a refresh in flight, whose stale reply the sequence then drops;
/// a refresh never preempts a change, whose reply carries the newer snapshot.
#derive(Eq)
priv enum SchedulePending {
  Refresh
  Change
}

///|
#derive(Eq)
priv enum ScheduleOwner {
  Device(@interop.ChannelId)
  Cloud(String?, Int32)
}

///|
/// Conversation navigation supplies only the initial choice.
fn Model::schedule_owner(self : Model) -> ScheduleOwner {
  let cloud = ScheduleOwner::Cloud(self.cloud_account(), self.account_epoch)
  match self.schedules.owner {
    Some(Device(channel)) if self.device(channel) is Some(_) => Device(channel)
    Some(Cloud(_, _)) if self.relay_account() is Some(_) => cloud
    _ if self.cloud_selected() || (!self.has_host() && self.account is Some(_)) =>
      cloud
    _ => Device(self.focused)
  }
}

///|
#derive(Eq)
priv struct SchedulePage {
  owner : ScheduleOwner?
  snapshot : @protocol.SchedulesReply
  form : ScheduleForm?
  pending : SchedulePending?
  sequence : Int32
  error : String?
  log : (String, String)?
  // The schedule whose card is asking whether to delete it.
  confirm_delete : String?
}

///|
fn Model::schedule_selector(self : Model) -> @select.Input[ScheduleOwner] {
  let cloud = if self.relay_account() is Some(_) &&
    self.cloud_account() is Some(account) {
    Some(ScheduleOwner::Cloud(Some(account), self.account_epoch))
  } else {
    None
  }
  let locked = self.schedules.changing() ||
    self.schedules.form is Some({ id: Some(_), .. })
  {
    label: ui(self.locale, RunOn),
    selected: self.schedule_owner(),
    choices: self.source_choices(cloud, channel => Device(channel), locked~),
  }
}

///|
fn Model::schedule_device(self : Model) -> DeviceState? {
  match self.schedules.owner {
    Some(Device(channel)) => self.device_state(channel)
    _ => None
  }
}

///|
fn SchedulePage::empty() -> SchedulePage {
  {
    owner: None,
    snapshot: { entries: [], runs: [], },
    form: None,
    pending: None,
    sequence: 0,
    error: None,
    log: None,
    confirm_delete: None,
  }
}

///|
/// An edit to one field of the schedule form.
priv enum ScheduleField {
  Name(String)
  /// `None` selects the automatic working folder.
  Workspace(String?)
  Task(String)
  Model(String)
  OneTime(Bool)
  Minutes(String)
  Timeout(String)
}

///|
/// How a schedules request ended.
priv enum ScheduleOutcome {
  /// The host's schedules after a refresh or an applied change.
  Snapshot(@protocol.SchedulesReply)
  /// The host declined the change, for a reason the user can correct.
  Declined(@protocol.ScheduleRefusal)
  /// The request did not complete; the bridge's description of why.
  BridgeFailed(String)
}

///|
fn ScheduleOutcome::of_change(
  reply : @protocol.ScheduleChangeReply,
) -> ScheduleOutcome {
  match reply {
    Changed(snapshot) => Snapshot(snapshot)
    Refused(reason) => Declined(reason)
  }
}

///|
priv enum SchedulePageMsg {
  SelectSource(ScheduleOwner)
  Poll
  New
  Edit(String)
  Field(ScheduleField)
  CloseForm
  Save(Bool)
  Action(String, @protocol.ScheduleAction)
  AskDelete(String)
  CancelDelete
  Loaded(ScheduleOwner, Int32, Bool, ScheduleOutcome)
  Log(String)
  LogLoaded(@interop.ChannelId, String, Result[String, String])
  CloseLog
  Open(@protocol.ScheduleRun)
  Opened(@interop.ChannelId, String, Result[@protocol.SessionsReply, String])
}

///|
/// Whether a save or action is awaiting its reply. Only then are the page's
/// controls unavailable; a background refresh leaves them usable.
fn SchedulePage::changing(self : SchedulePage) -> Bool {
  self.pending is Some(Change)
}

///|
priv enum ScheduleRequest {
  List
  Save(@protocol.ScheduleSavePayload)
  Action(@protocol.ScheduleActionPayload)
}

///|
async fn cloud_schedules(
  token : String,
  locale : @i18n.Locale,
  request : ScheduleRequest,
) -> ScheduleOutcome noraise {
  try {
    let (path, body) : (String, Json?) = match request {
      List => ("/v1/schedules", None)
      Save(payload) => ("/v1/schedules/save", Some(payload.to_json()))
      Action(payload) => ("/v1/schedules/action", Some(payload.to_json()))
    }
    let reply = @cloud_client.request(
      @cloud_client.cloud_origin,
      path,
      if body is None {
        Get
      } else {
        Post
      },
      token~,
      body?,
    )
    match request {
      List => Snapshot(@json.from_json(reply))
      _ => ScheduleOutcome::of_change(@json.from_json(reply))
    }
  } catch {
    @cloud_client.RequestError(Http(403 | 503)) if !(request is List) =>
      BridgeFailed(ui(locale, CloudSchedulesUnavailable))
    @cloud_client.RequestError(error) => BridgeFailed(error.text(locale))
    _ => BridgeFailed(@cloud_client.Failure::Malformed.text(locale))
  }
}

///|
async fn device_schedules(
  channel : @interop.ChannelId,
) -> @protocol.SchedulesReply {
  @interop.bridge_request(
    channel,
    @commands.schedules_list,
    @protocol.EmptyPayload::NoPayload,
  )
}

///|
fn request_schedules(
  dispatch : @cmd.Emit[Msg],
  model : Model,
  request : ScheduleRequest,
) -> (@cmd.Cmd, Model) {
  let page = model.schedules
  let pending : SchedulePending = match request {
    List => {
      guard page.pending is None else { return (@cmd.none, model) }
      Refresh
    }
    Save(_) | Action(_) => {
      guard !page.changing() && page.owner == Some(model.schedule_owner()) else {
        return (@cmd.none, model)
      }
      Change
    }
  }
  let owner = model.schedule_owner()
  let sequence = page.sequence + 1
  let cmd = @cmd.perform(
    result => {
      dispatch(
        SchedulePage(Loaded(owner, sequence, request is Save(_), result)),
      )
    },
    () => {
      match owner {
        Cloud(account, _) =>
          match model.relay_account() {
            Some(auth) if account == Some(auth.user.user_id) =>
              cloud_schedules(auth.token, model.locale, request)
            _ =>
              BridgeFailed(
                @cloud_client.Failure::Unauthorized.text(model.locale),
              )
          }
        Device(channel) =>
          try {
            match request {
              List => Snapshot(device_schedules(channel))
              Save(payload) =>
                ScheduleOutcome::of_change(
                  @interop.bridge_request(
                    channel, @commands.schedules_save, payload,
                  ),
                )
              Action(payload) =>
                ScheduleOutcome::of_change(
                  @interop.bridge_request(
                    channel, @commands.schedules_action, payload,
                  ),
                )
            }
          } catch {
            error => BridgeFailed(@interop.bridge_error_text(error))
          }
      }
    },
  )
  (
    cmd,
    {
      ..model,
      schedules: {
        ..page,
        owner: Some(owner),
        pending: Some(pending),
        sequence,
        error: if request is List {
          page.error
        } else {
          None
        },
      },
    },
  )
}

///|
fn open_schedules(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  let page = if model.schedules.owner == Some(model.schedule_owner()) {
    model.schedules
  } else {
    { ..SchedulePage::empty(), sequence: model.schedules.sequence, }
  }
  request_schedules(
    dispatch,
    {
      ..model.close_sidebar_tool_dialogs().with_drawer_closed(),
      schedules_dialog_open: true,
      schedules: page,
    },
    List,
  )
}

///|
fn schedule_client_now() -> Int64 {
  @interop.now_ms().to_int64()
}

///|
fn schedule_time(locale~ : @i18n.Locale = English, at : Int64) -> String {
  let ctor : @js.Value = @js.globalThis.get_with_string("Date")
  let date : @js.Value = ctor.new([@js.Value::cast_from(at.to_double())])
  date.apply_with_string("toLocaleString", [@js.Value::cast_from(locale.tag())])
}

///|
fn schedule_form_spec(
  owner : ScheduleOwner,
  locale~ : @i18n.Locale = English,
  form : ScheduleForm,
) -> Result[@protocol.ScheduleSpec, String] {
  let minutes = @string.parse_int(form.minutes) catch {
    _ => return Err(ui(locale, MinutesInteger))
  }
  let timeout = @string.parse_int(form.timeout) catch {
    _ => return Err(ui(locale, TimeoutInteger))
  }
  guard minutes >= 1 && minutes <= 525600 && timeout >= 1 && timeout <= 1440 else {
    return Err(ui(locale, ScheduleRange))
  }
  guard !form.name.is_blank() && !form.task.is_blank() else {
    return Err(ui(locale, ScheduleRequired))
  }
  Ok({
    name: form.name.trim().to_owned(),
    workspace: if owner is Device(_) {
      form.workspace
    } else {
      None
    },
    task: form.task,
    model: if form.model.is_blank() {
      None
    } else {
      Some(form.model.trim().to_owned())
    },
    timing: if form.once {
      Once(
        form.once_at.unwrap_or_else(() => {
          schedule_client_now() + minutes.to_int64() * 60000
        }),
      )
    } else {
      Every(minutes)
    },
    timeout_minutes: timeout,
  })
}

///|
fn update_schedules(
  dispatch : @cmd.Emit[Msg],
  msg : SchedulePageMsg,
  model : Model,
) -> (@cmd.Cmd, Model) {
  let page = model.schedules
  match msg {
    SelectSource(owner) => {
      guard model.schedules_dialog_open &&
        page.owner != Some(owner) &&
        model.schedule_selector().choices.any(c => {
          c.value == owner && c.available
        }) else {
        return (@cmd.none, model)
      }
      // A new draft can move, but its working folder belongs to one device.
      let schedules = {
        ..SchedulePage::empty(),
        owner: Some(owner),
        form: page.form.map(form => { ..form, workspace: None, }),
        sequence: page.sequence,
      }
      request_schedules(dispatch, { ..model, schedules, }, List)
    }
    Loaded(owner, sequence, saved, result) => {
      guard sequence == page.sequence &&
        page.owner == Some(owner) &&
        owner == model.schedule_owner() else {
        return (@cmd.none, model)
      }
      let page = match result {
        Snapshot(snapshot) =>
          {
            ..page,
            snapshot,
            pending: None,
            form: if saved {
              None
            } else {
              page.form
            },
          }
        // A declined save keeps its draft so the user can correct it.
        Declined(reason) =>
          {
            ..page,
            pending: None,
            error: Some(schedule_refusal_text(model.locale, reason)),
          }
        BridgeFailed(error) => { ..page, pending: None, error: Some(error), }
      }
      (@cmd.none, { ..model, schedules: page, })
    }
    Opened(channel, session, result) => {
      guard page.owner == Some(Device(channel)) && model.schedules_dialog_open else {
        return (@cmd.none, model)
      }
      let items = match result {
        Ok(reply) => @transcript.sessions_from_reply(reply, channel)
        Err(error) =>
          return (
            @cmd.none,
            { ..model, schedules: { ..page, error: Some(error), }, },
          )
      }
      guard items.iter().find_first(item => item.id == session) is Some(item) &&
        model.device_state(channel) is Some(dev) else {
        return (
          @cmd.none,
          {
            ..model,
            schedules: {
              ..page,
              error: Some(ui(model.locale, SessionUnavailable)),
            },
          },
        )
      }
      let sessions = dev.sessions.filter(existing => existing.id != session)
      sessions.push(item)
      // The session list proves this store exists even if its directory
      // notification was missed. Adopt it and fetch its placement before
      // relying on cached worktree metadata.
      let projects = dev.workspaces.copy()
      if !dev.has_workspace(item.workspace) {
        projects.push(Workspace(item.workspace))
      }
      let (placement_cmd, placed) = if dev.project_catalog is Some(Ok(_)) {
        adopt_projects(
          dispatch,
          channel,
          model.replace_device({ ..dev, sessions, }),
          projects,
          refresh_archived=false,
        )
      } else {
        // Place the run locally so it opens immediately, but retry the
        // canonical workspace catalog rather than marking it ready without
        // `chat_root` or an archive scan.
        let generation = dev.projects_request_generation + 1
        (
          fetch_projects(
            dispatch,
            channel,
            dev.connection_generation,
            generation,
          ),
          model.replace_device({
            ..dev,
            workspaces: projects,
            sessions,
            projects_request_generation: generation,
            project_catalog: None,
          }),
        )
      }
      let (open_cmd, opened) = update_msg(
        dispatch,
        OpenSession(channel, session),
        placed,
      )
      (
        @cmd.batch([placement_cmd, open_cmd]),
        { ..opened, schedules_dialog_open: false, },
      )
    }
    Poll => {
      guard model.wants_schedule_updates() else { return (@cmd.none, model) }
      if !model.schedules_dialog_open && model.scheduled_cloud_run() {
        guard model.cloud.list_status is (Idle | Failed) else {
          return (@cmd.none, model)
        }
        return update_cloud(dispatch, @cloud.Refresh, model)
      }
      if !model.schedules_dialog_open {
        return poll_scheduled_session(dispatch, model)
      }
      if page.owner != Some(model.schedule_owner()) {
        return open_schedules(dispatch, model)
      }
      request_schedules(dispatch, model, List)
    }
    New =>
      (
        @cmd.none,
        {
          ..model,
          schedules: { ..page, form: Some(ScheduleForm::empty()), error: None, },
        },
      )
    Edit(id) => {
      guard page.snapshot.entries.iter().find_first(entry => entry.id == id)
        is Some(entry) else {
        return (@cmd.none, model)
      }
      let form : ScheduleForm = {
        id: Some(id),
        name: entry.spec.name,
        workspace: entry.spec.workspace,
        task: entry.spec.task,
        model: entry.spec.model.unwrap_or(""),
        once: entry.spec.timing is Once(_),
        once_at: match entry.spec.timing {
          Once(at) => Some(at)
          Every(_) => None
        },
        minutes: match entry.spec.timing {
          Every(n) => n.to_string()
          Once(at) =>
            @cmp.maximum(1L, (at - schedule_client_now() + 59999) / 60000).to_string()
        },
        timeout: entry.spec.timeout_minutes.to_string(),
      }
      (
        @cmd.none,
        { ..model, schedules: { ..page, form: Some(form), error: None, }, },
      )
    }
    CloseForm =>
      (@cmd.none, { ..model, schedules: { ..page, form: None, error: None, }, })
    Field(field) => {
      guard page.form is Some(form) else { return (@cmd.none, model) }
      let form = match field {
        Name(name) => { ..form, name, }
        Workspace(workspace) => { ..form, workspace, }
        Task(task) => { ..form, task, }
        Model(model) => { ..form, model, }
        OneTime(once) => { ..form, once, once_at: None, }
        Minutes(minutes) => { ..form, minutes, once_at: None, }
        Timeout(timeout) => { ..form, timeout, }
      }
      (@cmd.none, { ..model, schedules: { ..page, form: Some(form), }, })
    }
    Save(run_now) => {
      guard !page.changing() && page.form is Some(form) else {
        return (@cmd.none, model)
      }
      match
        schedule_form_spec(model.schedule_owner(), locale=model.locale, form) {
        Err(error) =>
          (@cmd.none, { ..model, schedules: { ..page, error: Some(error), }, })
        Ok(spec) =>
          request_schedules(
            dispatch,
            model,
            Save({ id: form.id, spec, run_now, }),
          )
      }
    }
    Action(id, action) =>
      request_schedules(
        dispatch,
        { ..model, schedules: { ..page, confirm_delete: None, }, },
        Action({ id, action, }),
      )
    AskDelete(id) =>
      (
        @cmd.none,
        { ..model, schedules: { ..page, confirm_delete: Some(id), }, },
      )
    CancelDelete =>
      (@cmd.none, { ..model, schedules: { ..page, confirm_delete: None, }, })
    CloseLog => (@cmd.none, { ..model, schedules: { ..page, log: None, }, })
    Log(path) => {
      guard page.owner is Some(Device(channel)) else {
        return (@cmd.none, model)
      }
      (
        @cmd.custom_cmd(scheduler => {
          @js.Promise::from_async(() => {
            let result : Result[String, String] = try {
              let reply = @interop.bridge_request(
                channel,
                @commands.fs_read_file,
                { path, root: None, max_bytes: None, },
              )
              match reply {
                Content(content~, ..) => Ok(content)
                Oversized => Err(ui(model.locale, LogTooLarge))
                _ => Err(ui(model.locale, LogNotText))
              }
            } catch {
              error => Err(@interop.bridge_error_text(error))
            }
            scheduler.add(
              dispatch(SchedulePage(LogLoaded(channel, path, result))),
            )
          })
          |> ignore
        }),
        model,
      )
    }
    LogLoaded(channel, path, result) => {
      guard page.owner == Some(Device(channel)) && model.schedules_dialog_open else {
        return (@cmd.none, model)
      }
      match result {
        Ok(text) =>
          (
            @cmd.none,
            { ..model, schedules: { ..page, log: Some((path, text)), }, },
          )
        Err(error) =>
          if page.snapshot.runs
            .iter()
            .find_first(run => run.log_path == Some(path))
            is Some(run) &&
            run.status is Failed(message) {
            (
              @cmd.none,
              {
                ..model,
                schedules: {
                  ..page,
                  error: None,
                  log: Some(
                    (
                      path,
                      (
                        $|\{ui(model.locale, RecordedFailure)}
                        $|\{message}
                        $|
                        $|\{ui(model.locale, LogUnreadable)}
                        $|\{error}
                      ),
                    ),
                  ),
                },
              },
            )
          } else {
            (
              @cmd.none,
              { ..model, schedules: { ..page, error: Some(error), }, },
            )
          }
      }
    }
    Open(run) => {
      if page.owner is Some(Cloud(account, _)) {
        guard account is Some(account) &&
          page.owner == Some(model.schedule_owner()) &&
          !model.cloud.retired.contains(run.session) else {
          return (
            @cmd.none,
            {
              ..model,
              schedules: {
                ..page,
                error: Some(ui(model.locale, SessionUnavailable)),
              },
            },
          )
        }
        // The scheduler may have created this session since the last catalog read.
        let (refresh, next) = update_cloud(dispatch, @cloud.Refresh, model)
        let (open, next) = update_msg(
          dispatch,
          OpenCloudConversation(account~, session=run.session),
          next.close_sidebar_tool_dialogs(),
        )
        return (@cmd.batch([refresh, open]), next)
      }
      guard page.owner is Some(Device(channel)) else {
        return (@cmd.none, model)
      }
      (
        @cmd.custom_cmd(scheduler => {
          @js.Promise::from_async(() => {
            let result : Result[@protocol.SessionsReply, String] = Ok(
              @interop.bridge_request(
                channel,
                @commands.session_list,
                @protocol.EmptyPayload::NoPayload,
              ),
            ) catch {
              error => Err(@interop.bridge_error_text(error))
            }
            scheduler.add(
              dispatch(SchedulePage(Opened(channel, run.session, result))),
            )
          })
          |> ignore
        }),
        model,
      )
    }
  }
}

///|
#derive(Eq)
priv enum ScheduleCheck {
  Idle
  Checking
  Finished
}

///|
/// The chat needs only its own completion, even if the dialog targets a different host.
fn poll_scheduled_session(
  dispatch : @cmd.Emit[Msg],
  model : Model,
) -> (@cmd.Cmd, Model) {
  guard model.active_conversation() is Some(conv) && conv.schedule_check is Idle else {
    return (@cmd.none, model)
  }
  let cmd = @cmd.perform(
    status => {
      dispatch(
        FromDevice(
          conv.device,
          ScheduledSessionChecked(conv.session_id, status),
        ),
      )
    },
    () => {
      let snapshot = device_schedules(conv.device) catch { _ => return Idle }
      if snapshot.runs.any(run => {
          run.session == conv.session_id && !(run.status is Running)
        }) {
        Finished
      } else {
        Idle
      }
    },
  )
  (cmd, model.replace_conversation({ ..conv, schedule_check: Checking, }))
}

///|
// A scheduled CLI accepts no follow-up input. Until its host snapshot arrives,
// a scheduled session remains read-only rather than exposing a dead composer.
fn Model::scheduled_session_read_only(
  self : Model,
  conv : Conversation,
) -> Bool {
  if conv.schedule_check is Finished {
    return false
  }
  if self.schedules.owner == Some(Device(conv.device)) &&
    self.schedules.snapshot.runs
    .iter()
    .find_first(run => run.session == conv.session_id)
    is Some(run) {
    return run.status is Running
  }
  conv.session_id.has_prefix("scheduled-")
}

///|
fn Model::scheduled_cloud_run(self : Model) -> Bool {
  self.screen is Chat &&
  self.cloud_identity() is Some(@interop.Cloud(account~, session~)) &&
  self.cloud_account() == Some(account) &&
  self.cloud.is_scheduled(session)
}

///|
fn Model::wants_schedule_updates(self : Model) -> Bool {
  self.schedules_dialog_open ||
  self.scheduled_cloud_run() ||
  (
    self.screen is Chat &&
    self.active_conversation() is Some(conv) &&
    self.scheduled_session_read_only(conv)
  )
}

///|
fn schedule_state_text(
  locale : @i18n.Locale,
  entry : @protocol.ScheduleEntry,
) -> String {
  if entry.run_requested {
    return ui(locale, QueuedLabel)
  }
  match entry.state {
    Active(next_at~) => ui(locale, NextLabel) + schedule_time(locale~, next_at)
    Paused(Manual) => ui(locale, PausedStatus)
    Paused(InsufficientCredits) => ui(locale, CreditPauseStatus)
    Completed => ui(locale, FinishedStatus)
  }
}

///|
fn schedule_can_resume(entry : @protocol.ScheduleEntry, now : Int64) -> Bool {
  entry.state is Paused(_) && !(entry.spec.timing is Once(at) && at <= now)
}
