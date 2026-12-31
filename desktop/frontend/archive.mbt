// The sidebar's archive flow: `archive_session` asks the host to move a
// conversation's durable record into its store's `archived` twin,
// `unarchive_session` moves it back, `delete_archived_session` permanently
// removes its archived record, and `archived_sessions` reads the remaining
// conversations back. Successful ops reply with archived groups in
// the same shape as `list_sessions`; archive can instead return a structured
// dirty-checkout confirmation state. Since the actions move records between
// the stores the sidebar lists, both commands refresh the live list too.
// `delete_session` permanently removes a live record without the stop in the
// archive; `check_delete_session` asks first what goes with it.

///|
/// The exact live or archived row awaiting permanent-deletion confirmation.
/// The visible title is captured with the identity so another render cannot
/// make the dialog appear to authorize a different conversation.
#derive(Eq)
priv struct DeleteConfirm {
  channel : @interop.ChannelId
  key : ArchiveRecordKey
  title : String
  target : DeleteTarget
  project : Bool
}

///|
#derive(Eq)
priv enum DeletePrompt {
  HostDelete(DeleteConfirm)
  CloudDelete(account~ : String, session~ : String, title~ : String)
  CloudProjectDelete(account~ : String, project~ : @workspace_types.Project)
}

///|
#derive(Eq)
priv enum DeleteDialogState {
  Empty
  Open(DeletePrompt)
  Closed(DeletePrompt)
}

///|
fn DeleteDialogState::close(self : DeleteDialogState) -> DeleteDialogState {
  match self {
    Open(prompt) => Closed(prompt)
    Empty | Closed(_) => self
  }
}

///|
/// Which record a confirmation is about, with what only that kind carries.
#derive(Eq)
priv enum DeleteTarget {
  // The parent plus every descendant visible in the same archived snapshot.
  // Host notifications still cover a child created after that snapshot.
  ArchivedChat(sessions~ : Array[String])
  // The worktree checkout the host reported goes with the chat, if any. An
  // archived chat has none: its checkout went when it was archived.
  LiveChat(checkout~ : @protocol.CheckoutRemoval?)
}

///|
/// One confirmed delete still out with the host: the conversation the user
/// chose and the family it removes, captured when the user confirmed.
#derive(Eq)
priv struct ConfirmedDelete {
  channel : @interop.ChannelId
  key : ArchiveRecordKey
  // The chosen session and every sub-run descendant this page listed beside
  // it in the same store. The host deletes those together and announces them
  // one by one; a catalog refresh between the removal and its announcement
  // must not make a member look foreign.
  family : Array[String]
}

///|
/// The conversation a sub-run or side chat was made from.
fn family_parent(session : String) -> String? {
  match @transcript.subrun_parent(session) {
    Some(parent) => Some(parent)
    None => @protocol.split_side_chat_id(session)
  }
}

///|
/// Whether `candidate` is in `ancestor`'s family: a sub-run or side chat
/// descended from it. Walk the structural `-sr-N` and `-sc-<token>` suffixes
/// as the host does, so an unrelated id that merely shares a prefix is not
/// taken for a descendant.
fn is_family_descendant(candidate : String, ancestor : String) -> Bool {
  let mut current = candidate
  while family_parent(current) is Some(parent) {
    if parent == ancestor {
      return true
    }
    current = parent
  }
  false
}

///|
/// Whether this page confirmed a delete that removes `key`.
fn Model::owns_deletion(
  self : Model,
  channel : @interop.ChannelId,
  key : ArchiveRecordKey,
) -> Bool {
  self.deletes_in_flight.any(entry => {
    entry.channel == channel &&
    entry.key.workspace == key.workspace &&
    entry.family.contains(key.session)
  })
}

///|
/// Record a confirmed delete of `key` from `record`'s store, whose rows
/// `listed` holds. The host removes sub-run and side-chat descendants from that
/// store only, so a child archived apart from a live parent is not part of the
/// parent's delete. A descendant opened from a transcript link can be on screen before
/// the catalog lists it, so opened conversations count as well.
fn Model::confirm_delete(
  self : Model,
  channel : @interop.ChannelId,
  key : ArchiveRecordKey,
  record : ConversationRecord,
  listed : Array[@transcript.SessionListItem],
) -> Array[ConfirmedDelete] {
  let family = [key.session]
  for item in listed {
    if item.workspace == key.workspace &&
      is_family_descendant(item.id, key.session) {
      family.push(item.id)
    }
  }
  for conv in self.conversations {
    if conv.device == channel &&
      conv.store() == key.workspace &&
      conv.record == record &&
      is_family_descendant(conv.session_id, key.session) &&
      !family.contains(conv.session_id) {
      family.push(conv.session_id)
    }
  }
  self.deletes_in_flight.copy()..push({ channel, key, family, })
}

///|
/// End one confirmed delete of `key`. Deleting the same chat again while an
/// earlier delete is out adds a separate entry, so each settles only itself.
fn Model::settle_delete(
  self : Model,
  channel : @interop.ChannelId,
  key : ArchiveRecordKey,
) -> Model {
  let deletes = self.deletes_in_flight.copy()
  if deletes.search_by(entry => entry.channel == channel && entry.key == key)
    is Some(index) {
    deletes.remove(index) |> ignore
  }
  { ..self, deletes_in_flight: deletes, }
}

///|
fn fetch_archived(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  connection_generation : Int32,
  request_generation : Int32,
) -> @cmd.Cmd {
  let dispatch = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel,
        @commands.session_list_archived,
        @protocol.EmptyPayload::NoPayload,
      ) catch {
        error => {
          scheduler.add(
            dispatch(
              ArchivedFailed(
                message=@interop.bridge_error_text(error),
                connection_generation~,
                request_generation~,
              ),
            ),
          )
          return
        }
      }
      // Navigation can establish absence only from a complete inventory.
      // Keep store failures distinct from an empty archived list.
      for group in reply.groups {
        if !group.error.is_empty() {
          scheduler.add(
            dispatch(
              ArchivedFailed(
                message="\{group.workspace}: \{group.error}",
                connection_generation~,
                request_generation~,
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        dispatch(
          ArchivedLoaded(
            @transcript.sessions_from_reply(reply, channel),
            connection_generation~,
            request_generation~,
            fresh_session=generated_session_id(),
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
fn archive_session(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  session : String,
  connection_generation : Int32,
  sessions_request_generation : Int32,
  archived_request_generation : Int32,
  force~ : Bool = false,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      archive_session_into(
        scheduler, dispatch, channel, session, connection_generation, sessions_request_generation,
        archived_request_generation, force,
      )
    })
    |> ignore
  })
}

///|
async fn archive_session_into(
  scheduler : &@cmd.Scheduler,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  session : String,
  connection_generation : Int32,
  sessions_request_generation : Int32,
  archived_request_generation : Int32,
  force : Bool,
) -> Unit noraise {
  let reply = @interop.bridge_request(
    channel,
    @commands.session_archive,
    // Archiving removes the conversation's checkout but retains its placement;
    // the retry after the discard-confirmation dialog carries force on the
    // wire.
    { session, force: if force { Some(true) } else { None }, },
  ) catch {
    error => {
      scheduler.add(
        dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))(
          ArchiveFailed(@interop.bridge_error_text(error)),
        ),
      )
      return
    }
  }
  match reply {
    NeedsForce(refusal) =>
      scheduler.add(
        dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))(
          ArchiveNeedsForce(session~, refusal~),
        ),
      )
    Archived(reply) =>
      apply_archive_list_reply(
        scheduler, dispatch, channel, reply, connection_generation, sessions_request_generation,
        archived_request_generation,
      )
  }
}

///|
fn unarchive_session(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  session : String,
  connection_generation : Int32,
  sessions_request_generation : Int32,
  archived_request_generation : Int32,
) -> @cmd.Cmd {
  archive_action(
    dispatch,
    channel,
    @commands.session_unarchive,
    { session, force: None, },
    connection_generation,
    sessions_request_generation,
    archived_request_generation,
  )
}

///|
/// Permanently delete one archived conversation. The response carries the
/// remaining archived list; the deleted identity is kept beside it because
/// list replies are unversioned and can race the host's notification.
fn delete_archived_session(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  key : ArchiveRecordKey,
  sessions : Array[String],
  connection_generation : Int32,
  archived_request_generation : Int32,
) -> @cmd.Cmd {
  guard key.workspace_payload(channel) is Some(workspace) else {
    return @cmd.none
  }
  let device_dispatch = dispatch.map((msg : DeviceMsg) => {
    FromDevice(channel, msg)
  })
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel,
        @commands.session_delete_archived,
        { session: key.session, workspace, },
      ) catch {
        error => {
          scheduler.add(
            device_dispatch(
              DeleteFailed(
                @interop.bridge_error_text(error),
                deleting=Some(key),
              ),
            ),
          )
          return
        }
      }
      scheduler.add(
        device_dispatch(
          ArchivedDeleted(
            key~,
            sessions~,
            items=@transcript.sessions_from_reply(reply, channel),
            connection_generation~,
            request_generation=archived_request_generation,
            fresh_session=generated_session_id(),
          ),
        ),
      )
    })
    |> ignore
  })
}

///|
/// Ask the host what deleting one live conversation would remove besides its
/// record. The confirmation is staged from the answer, so it states what the
/// host will do instead of what this page's lists suggest.
fn check_delete_session(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  key : ArchiveRecordKey,
) -> @cmd.Cmd {
  guard key.workspace_payload(channel) is Some(workspace) else {
    return @cmd.none
  }
  let device_dispatch = dispatch.map((msg : DeviceMsg) => {
    FromDevice(channel, msg)
  })
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel,
        @commands.session_delete_check,
        { session: key.session, workspace, },
      ) catch {
        error => {
          scheduler.add(
            device_dispatch(
              DeleteFailed(@interop.bridge_error_text(error), deleting=None),
            ),
          )
          return
        }
      }
      scheduler.add(
        device_dispatch(DeleteChecked(key~, checkout=reply.checkout)),
      )
    })
    |> ignore
  })
}

///|
/// Permanently delete one live conversation, agreeing to exactly what the
/// confirmation showed: `checkout` is the host's account the dialog was
/// built from. A committed delete folds nothing from its reply: the host
/// announces every removed identity through `session.changed`, to this
/// client like any other. If more would go than the dialog said — a checkout
/// that appeared or turned dirty since — the host reports it instead, and
/// the same dialog asks again.
fn delete_session(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  key : ArchiveRecordKey,
  checkout : @protocol.CheckoutRemoval?,
) -> @cmd.Cmd {
  guard key.workspace_payload(channel) is Some(workspace) else {
    return @cmd.none
  }
  let payload : @protocol.SessionDeletePayload = match checkout {
    Some({ worktree, dirty_path_count, .. }) =>
      {
        session: key.session,
        workspace,
        worktree: Some(worktree),
        force: if dirty_path_count > 0 {
          Some(true)
        } else {
          None
        },
      }
    None => { session: key.session, workspace, worktree: None, force: None, }
  }
  let device_dispatch = dispatch.map((msg : DeviceMsg) => {
    FromDevice(channel, msg)
  })
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(
        channel, @commands.session_delete, payload,
      ) catch {
        error => {
          scheduler.add(
            device_dispatch(
              DeleteFailed(
                @interop.bridge_error_text(error),
                deleting=Some(key),
              ),
            ),
          )
          return
        }
      }
      if reply is Unconfirmed(checkout) {
        scheduler.add(device_dispatch(DeleteStopped(key~, checkout~)))
      }
    })
    |> ignore
  })
}

///|
/// The confirmation's body. It names what disappears and what survives so
/// the user does not have to infer filesystem or Git consequences from the
/// word "delete": for a live chat that is the host's own account of its
/// worktree checkout.
fn DeleteConfirm::message(
  locale~ : @i18n.Locale = English,
  self : DeleteConfirm,
) -> String {
  let title = self.title
  dynamic_text(
    locale,
    match self.target {
      LiveChat(checkout=Some({ dirty_paths, dirty_path_count, .. })) if dirty_path_count >
        0 =>
        DDeleteDirtyWorktreeConversation(
          title,
          @composer.dirty_paths_preview(dirty_paths, dirty_path_count),
        )
      LiveChat(checkout=Some(_)) => DDeleteWorktreeConversation(title)
      // Older hosts list independent records without advertising their
      // store. Only registered projects guarantee that files survive.
      LiveChat(checkout=None) | ArchivedChat(..) =>
        if self.project {
          DDeleteConversation(title)
        } else {
          DDeleteIndependentConversation(title)
        }
    },
  )
}

///|
fn delete_prompt(
  locale : @i18n.Locale,
  confirm : DeleteDialogState,
  cloud : @cloud.State,
) -> (String, Bool) {
  let message = match confirm {
    Open(HostDelete(confirm)) | Closed(HostDelete(confirm)) =>
      confirm.message(locale~)
    Open(CloudDelete(title~, ..)) | Closed(CloudDelete(title~, ..)) =>
      dynamic_text(locale, DDeleteCloudConversation(title))
    Open(CloudProjectDelete(project~, ..))
    | Closed(CloudProjectDelete(project~, ..)) =>
      dynamic_text(locale, DDeleteCloudProject(project.name))
    Empty => ""
  }
  let enabled = match confirm {
    Open(HostDelete(_)) | Closed(HostDelete(_)) => true
    Open(CloudDelete(account~, session~, ..))
    | Closed(CloudDelete(account~, session~, ..)) =>
      cloud.user_id == Some(account) && cloud.can_delete(session)
    Open(CloudProjectDelete(account~, project~))
    | Closed(CloudProjectDelete(account~, project~)) =>
      cloud.user_id == Some(account) &&
      cloud.project_request is None &&
      cloud.project_name(project.id) == Some(project.name)
    Empty => false
  }
  (message, enabled)
}

///|
#derive(Eq)
priv struct DeleteDialogInput {
  title : String
  message : String
  confirm_enabled : Bool
}

///|
fn Model::delete_dialog_input(self : Model) -> DeleteDialogInput? {
  guard self.web_delete_open() else { return None }
  let (message, confirm_enabled) = delete_prompt(
    self.locale,
    self.delete_confirm,
    self.cloud,
  )
  let title = if self.delete_confirm is Open(CloudProjectDelete(..)) {
    @sidebar_messages.text(self.locale, DeleteProject)
  } else {
    shell_text(self.locale, DeleteChatQuestion)
  }
  Some({ title, message, confirm_enabled, })
}

///|
/// Permanent deletion requires a second, explicit click.
fn delete_confirm_modal(
  state : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  @modal.view(
    id="delete-chat-dialog",
    target=state.map(Model::delete_dialog_input),
    on_close=emit(CancelDeleteSession),
    on_open_sub=close => {
      @dismiss.on_back("delete-chat-back", level=TopLayer, _ => close)
    },
    class="dialog-size-small confirmation-dialog",
    children=(modal, input_val) => {
      input_val.view2(locale, (input, locale) => {
        @html.fragment([
          @modal.header(@modal.title(modal~, input.title)),
          @html.div(input.message),
          @modal.footer([
            @rui.button(
              variant=Outline,
              on_click=modal.close(),
              shell_text(locale, CancelLabel),
            ),
            @rui.button(
              id="delete-chat-confirm",
              variant=Destructive,
              disabled=!input.confirm_enabled,
              on_click=emit(ConfirmDeleteSession),
              shell_text(locale, DeletePermanently),
            ),
          ]),
        ])
      })
    },
  )
}

///|
fn archive_action(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  command : @commands.Command[@protocol.SessionPayload, @protocol.SessionsReply],
  payload : @protocol.SessionPayload,
  connection_generation : Int32,
  sessions_request_generation : Int32,
  archived_request_generation : Int32,
) -> @cmd.Cmd {
  let device_dispatch = dispatch.map((msg : DeviceMsg) => {
    FromDevice(channel, msg)
  })
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let reply = @interop.bridge_request(channel, command, payload) catch {
        error => {
          scheduler.add(
            device_dispatch(ArchiveFailed(@interop.bridge_error_text(error))),
          )
          return
        }
      }
      apply_archive_list_reply(
        scheduler, dispatch, channel, reply, connection_generation, sessions_request_generation,
        archived_request_generation,
      )
    })
    |> ignore
  })
}

///|
/// Fold the archived-list reply from a successful archive/unarchive, then
/// refresh the live list that the record move made stale.
async fn apply_archive_list_reply(
  scheduler : &@cmd.Scheduler,
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  reply : @protocol.SessionsReply,
  connection_generation : Int32,
  sessions_request_generation : Int32,
  archived_request_generation : Int32,
) -> Unit noraise {
  scheduler.add(
    dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))(
      ArchivedLoaded(
        @transcript.sessions_from_reply(reply, channel),
        connection_generation~,
        request_generation=archived_request_generation,
        fresh_session=generated_session_id(),
      ),
    ),
  )
  // The record moved between the live and archived stores; the sidebar's
  // live list is stale until re-fetched.
  refresh_sessions_into(
    scheduler, dispatch, channel, connection_generation, sessions_request_generation,
  )
}
