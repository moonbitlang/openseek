// The dialog is shared across devices and Cloud. A device moves records
// between two stores and broadcasts changes. Cloud updates its catalog
// on the authenticated HTTP reply.

///|
/// A device record is scoped to a store. Only an archived device record
/// carries the snapshot of descendants to remove with it.
#derive(Eq)
priv enum DeleteRecord {
  HostChat(@interop.ChannelId, ArchiveRecordKey)
  ArchivedChat(@interop.ChannelId, ArchiveRecordKey, Array[String])
  CloudChat(String, String)
}

///|
#derive(Eq)
priv struct DeleteConfirm {
  record : DeleteRecord
  title : String
  project : Bool
  checkout : @protocol.CheckoutRemoval?
}

///|
#derive(Eq)
priv enum DeletePrompt {
  ChatDelete(DeleteConfirm)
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
/// A preflight and a refusal after confirmation have the same result.
/// Only the last requested record can open a dialog, using its current title.
fn Model::delete_checked(
  self : Model,
  record : DeleteRecord,
  checkout : @protocol.CheckoutRemoval?,
) -> Model {
  guard self.delete_pending == Some(record) else { return self }
  self.open_delete(record, checkout)
}

///|
/// Presenting any new target supersedes every outstanding deletion preview.
fn Model::present_delete(self : Model, prompt : DeletePrompt) -> Model {
  { ..self, delete_pending: None, delete_confirm: Open(prompt), }
}

///|
fn Model::open_delete(
  self : Model,
  record : DeleteRecord,
  checkout : @protocol.CheckoutRemoval?,
) -> Model {
  let next = { ..self, delete_pending: None, }
  let (title, project) = match record {
    CloudChat(account, session) => {
      guard self.cloud.can_delete(session) &&
        self.cloud_session(account, session) is Some(row) else {
        return next
      }
      (
        row.title.unwrap_or(shell_text(self.locale, NewChatLabel)),
        row.location.project_id() is Some(_),
      )
    }
    HostChat(channel, key) | ArchivedChat(channel, key, _) => {
      guard self.device_state(channel) is Some(dev) else { return next }
      let rows = if record is HostChat(_, _) {
        dev.sessions
      } else {
        dev.archived
      }
      guard rows.iter().find_first(item => key.matches(item)) is Some(item) else {
        return next
      }
      (session_item_label(item), dev.has_workspace(key.workspace))
    }
  }
  next.present_delete(ChatDelete({ record, title, project, checkout, }))
}

///|
fn ArchiveConfirm::still_bound(self : ArchiveConfirm, model : Model) -> Bool {
  // Device bindings are invalidated by WorktreesChanged.
  guard self.owner is Cloud(account~, session~) else { return true }
  model.cloud_session(account, session) is Some(row) &&
  !row.archived &&
  model.cloud.bound_worktree(session) == Some(self.refusal.worktree)
}

///|
fn Model::cloud_confirmations(
  self : Model,
  action : @cloud.PageAction?,
  reset : Bool,
) -> Model {
  let archive_confirm = match (action, self.cloud.user_id) {
    (Some(ConfirmArchive(session, refusal)), Some(account)) if self.cloud.can_edit(
        session,
        Archive(true),
      ) => Some(ArchiveConfirm::{ owner: Cloud(account~, session~), refusal, })
    _ => self.archive_confirm
  }
  let next = {
    ..self,
    archive_confirm: archive_confirm.filter(confirm => {
      !(reset && confirm.owner is Cloud(..)) && confirm.still_bound(self)
    }),
  }
  if action is Some(ConfirmDelete(session, checkout)) &&
    self.cloud.user_id is Some(account) {
    return next.delete_checked(CloudChat(account, session), checkout)
  }
  if self.delete_pending is Some(CloudChat(account, session)) &&
    (
      reset ||
      self.cloud.user_id != Some(account) ||
      !self.cloud.deletions.contains(session)
    ) {
    return { ..next, delete_pending: None, }
  }
  next
}

///|
fn Model::confirm_delete_prompt(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  shown : DeleteDialogState,
) -> (@cmd.Cmd, Model) {
  guard shown is Open(prompt) && self.delete_confirm == shown else {
    return (@cmd.none, self)
  }
  let closed = { ..self, delete_confirm: self.delete_confirm.close(), }
  guard prompt is ChatDelete({ record, checkout, .. }) else {
    guard prompt is CloudProjectDelete(account~, project~) &&
      self.cloud_account() == Some(account) &&
      self.cloud.project_name(project.id) == Some(project.name) else {
      return (@cmd.none, closed)
    }
    return update_cloud(
      dispatch,
      @cloud.ChangeProject(account, DeleteProject(project.id)),
      closed,
    )
  }
  // A live delete can be refused with a new preview, e.g. when a shared
  // checkout has lost its other user since the first confirmation.
  let pending = { ..closed, delete_pending: Some(record), }
  match record {
    CloudChat(account, session) => {
      guard self.cloud_account() == Some(account) else {
        return (@cmd.none, closed)
      }
      update_cloud(dispatch, @cloud.Delete(session, Confirm(checkout)), pending)
    }
    HostChat(channel, key) => {
      guard self.device_state(channel) is Some(dev) else {
        return (@cmd.none, closed)
      }
      (
        delete_session(dispatch, channel, key, Confirm(checkout)),
        {
          ..pending,
          deletes_in_flight: self.confirm_delete(
            channel,
            key,
            LiveRecord,
            dev.sessions,
          ),
        },
      )
    }
    ArchivedChat(channel, key, sessions) => {
      guard self.device_state(channel) is Some(dev) else {
        return (@cmd.none, closed)
      }
      let archived_request_generation = dev.archived_request_generation + 1
      (
        delete_archived_session(
          dispatch,
          channel,
          key,
          sessions,
          dev.connection_generation,
          archived_request_generation,
        ),
        {
          ..closed.replace_device({ ..dev, archived_request_generation, }),
          deletes_in_flight: self.confirm_delete(
            channel,
            key,
            ArchivedRecord,
            dev.archived,
          ),
        },
      )
    }
  }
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
fn Model::set_archived(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  owner : @interop.ConversationIdentity,
  archived : Bool,
  force~ : Bool = false,
) -> (@cmd.Cmd, Model) {
  match owner {
    Cloud(account~, session~) =>
      update_cloud(
        dispatch,
        if force {
          @cloud.DiscardAndArchive(account~, session~)
        } else {
          @cloud.Edit(account~, session~, edit=Archive(archived))
        },
        self,
      )
    Host({ channel, session, }) => {
      guard self.device_state(channel) is Some(dev) else {
        return (@cmd.none, self)
      }
      let sessions_request_generation = dev.sessions_request_generation + 1
      let archived_request_generation = dev.archived_request_generation + 1
      let cmd = change_host_archive(
        dispatch,
        channel,
        session,
        archived,
        force,
        dev.connection_generation,
        sessions_request_generation,
        archived_request_generation,
      )
      (
        cmd,
        self.replace_device({
          ..dev,
          sessions_request_generation,
          archived_request_generation,
        }),
      )
    }
  }
}

///|
/// A restore and a successful archive return the same archived list.
fn change_host_archive(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  session : String,
  archived : Bool,
  force : Bool,
  connection_generation : Int32,
  sessions_request_generation : Int32,
  archived_request_generation : Int32,
) -> @cmd.Cmd {
  let emit = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  let payload : @protocol.SessionPayload = {
    session,
    force: if force {
      Some(true)
    } else {
      None
    },
  }
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let result : @protocol.ArchiveReply = try {
        if archived {
          @interop.bridge_request(channel, @commands.session_archive, payload)
        } else {
          Archived(
            @interop.bridge_request(
              channel, @commands.session_unarchive, payload,
            ),
          )
        }
      } catch {
        error => {
          scheduler.add(emit(ArchiveFailed(@interop.bridge_error_text(error))))
          return
        }
      }
      let reply = match result {
        NeedsForce(refusal) => {
          scheduler.add(emit(ArchiveNeedsForce(session~, refusal~)))
          return
        }
        Archived(reply) => reply
      }
      scheduler.add(
        emit(
          ArchivedLoaded(
            @transcript.sessions_from_reply(reply, channel),
            connection_generation~,
            request_generation=archived_request_generation,
            fresh_session=generated_session_id(),
          ),
        ),
      )
      refresh_sessions_into(
        scheduler, dispatch, channel, connection_generation, sessions_request_generation,
      )
    })
    |> ignore
  })
}

///|
/// Keep the deleted identity beside the unversioned list reply because it
/// can race the host notification.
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
/// A committed device delete is announced by session.changed. An unexpected
/// checkout or new edits instead require another confirmation.
fn delete_session(
  dispatch : @cmd.Emit[Msg],
  channel : @interop.ChannelId,
  key : ArchiveRecordKey,
  deletion : @interop.SessionDeletion,
) -> @cmd.Cmd {
  guard key.workspace_payload(channel) is Some(workspace) else {
    return @cmd.none
  }
  let emit = dispatch.map((msg : DeviceMsg) => FromDevice(channel, msg))
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      let session = key.session
      try {
        match deletion {
          Preview => {
            let reply = @interop.bridge_request(
              channel,
              @commands.session_delete_check,
              { session, workspace, },
            )
            scheduler.add(emit(DeleteChecked(key~, checkout=reply.checkout)))
          }
          Confirm(checkout) => {
            let reply = @interop.bridge_request(
              channel,
              @commands.session_delete,
              {
                session,
                workspace,
                worktree: checkout.map(item => item.worktree),
                force: if checkout.map_or(false, @interop.discard_changes) {
                  Some(true)
                } else {
                  None
                },
              },
            )
            if reply is Unconfirmed(checkout) {
              scheduler.add(emit(DeleteStopped(key~, checkout~)))
            }
          }
        }
      } catch {
        error => {
          let deleting = if deletion is Confirm(_) { Some(key) } else { None }
          scheduler.add(
            emit(DeleteFailed(@interop.bridge_error_text(error), deleting~)),
          )
        }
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
    match self.checkout {
      Some(checkout) if @interop.discard_changes(checkout) =>
        DDeleteDirtyWorktreeConversation(
          title,
          @composer.dirty_paths_preview(
            checkout.dirty_paths,
            checkout.dirty_path_count,
          ),
        )
      Some(_) => DDeleteWorktreeConversation(title)
      None if self.record is CloudChat(_, _) => DDeleteCloudConversation(title)
      // Only a registered device project guarantees its files survive.
      None if self.project => DDeleteConversation(title)
      None => DDeleteIndependentConversation(title)
    },
  )
}

///|
fn delete_prompt(
  locale : @i18n.Locale,
  confirm : DeleteDialogState,
  cloud : @cloud.State,
) -> (String, Bool) {
  guard confirm is (Open(prompt) | Closed(prompt)) else { return ("", false) }
  match prompt {
    ChatDelete(chat) =>
      (
        chat.message(locale~),
        match chat.record {
          CloudChat(account, session) =>
            cloud.user_id == Some(account) && cloud.can_delete(session)
          _ => true
        },
      )
    CloudProjectDelete(account~, project~) =>
      (
        dynamic_text(locale, DDeleteCloudProject(project.name)),
        cloud.user_id == Some(account) &&
        cloud.project_request is None &&
        cloud.project_name(project.id) == Some(project.name),
      )
  }
}

///|
/// Permanent deletion requires a second, explicit click.
fn delete_modal(
  locale~ : @i18n.Locale = English,
  dispatch : @cmd.Emit[Msg],
  confirm : DeleteDialogState,
  cloud : @cloud.State,
) -> @html.Html {
  let (message, enabled) = delete_prompt(locale, confirm, cloud)
  let cancel = dispatch(CancelDeleteSession)
  @ui.confirmation_dialog(
    id="delete-chat-dialog",
    cancel_label=shell_text(locale, CancelLabel),
    confirm_label=shell_text(locale, DeletePermanently),
    confirm_id="delete-chat-confirm",
    destructive=true,
    confirm_disabled=!enabled,
    on_cancel=cancel,
    Some({
      title: if confirm
        is (Open(CloudProjectDelete(..)) | Closed(CloudProjectDelete(..))) {
        @sidebar_messages.text(locale, DeleteProject)
      } else {
        shell_text(locale, DeleteChatQuestion)
      },
      message,
      cancel: Run(cancel),
      confirm: dispatch(ConfirmDeleteSession(confirm)),
    }),
  )
}
