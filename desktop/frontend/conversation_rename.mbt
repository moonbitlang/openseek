// Root-owned coordination for renaming a conversation in place. The sidebar
// row renders the title field; the draft and the asynchronous rename live in
// the application model.

///|
#derive(Eq)
priv struct ConversationRename {
  id : @conversation.Id
  scope : String?
  // The title when editing began: a draft that still matches it saves nothing.
  original : String
  draft : String
  saving : Bool
  // The pending save began as focus left the field, so its answer must not
  // pull focus back to the row.
  focus_left : Bool
}

///|
fn Model::decorate_conversation_input(
  self : Model,
  input : @conversation.Input,
) -> @conversation.Input {
  let openseek = match input.id.source() {
    @conversation.OpenSeekLive | @conversation.OpenSeekArchived => true
    _ => false
  }
  let selected = match input.id.source() {
    @conversation.OpenSeekLive | @conversation.OpenSeekArchived =>
      // Remembered OpenSeek selection survives page switches, but its row
      // must stop highlighting while Codex or another page is on screen.
      self.screen is Chat &&
      self
      .conversation_selection()
      .map_or(false, selection => selection.matches_id(input.id))
    _ => input.active
  }
  let load_failed = selected &&
    self.conversation_load_failure is Some(failure) &&
    failure.target.matches_id(input.id)
  let loading = openseek &&
    selected &&
    !self.selected_conversation_loaded() &&
    !load_failed
  let rename = self.conversation_rename_input(input.id)
  { ..input, active: selected, loading, load_failed, rename, }
}

///|
fn Model::conversation_rename_input(
  self : Model,
  id : @conversation.Id,
) -> @conversation.Rename? {
  self.conversation_rename.bind(rename => rename.row_input(id))
}

///|
fn ConversationRename::row_input(
  self : ConversationRename,
  id : @conversation.Id,
) -> @conversation.Rename? {
  guard self.id == id else { return None }
  Some({ draft: self.draft, saving: self.saving, scope: self.scope, })
}

///|
/// Put the caret in the row's title field with the whole title selected.
fn focus_conversation_rename() -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if @dom.document()
        .get_element_by_id(@conversation.RenameFieldId)
        .to_option()
        is Some(input) {
        if input.to_html_element() is Some(element) {
          element.focus()
        }
        let _ : @js.Value = @js.Value::cast_from(input).apply_with_string(
          "select",
          ([] : FixedArray[@js.Value]),
        )
      }
    },
    kind=@cmd.after_render,
  )
}

///|
/// Hand focus from the closing title field back to the row's title, for an
/// edit that ended with focus still in the field.
fn ConversationRename::focus_title(self : ConversationRename) -> @cmd.Cmd {
  @cmd.custom_cmd(
    _ => {
      if @dom.document()
        .get_element_by_id(@conversation.open_id(self.id, scope?=self.scope))
        .to_option()
        is Some(title) &&
        title.to_html_element() is Some(title) {
        title.focus()
      }
    },
    kind=@cmd.after_render,
  )
}

///|
#derive(Eq)
priv enum ConversationRenameFailure {
  UnavailableChannel
  UnavailableWorkspace
  UnsupportedConversation
  Bridge(@interop.BridgeProblem)
  Cloud(@cloud_client.Failure)
}

///|
/// Apply one edit from the row's title field. Like the Finder's name field,
/// Enter and moving focus away both commit, and a blank or unchanged name
/// keeps the current title without a save. While a save is in flight the
/// field is locked and only the host's answer ends the edit.
fn Model::edit_conversation_rename(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  rename : ConversationRename,
  edit : @conversation.RenameEdit,
) -> (@cmd.Cmd, Model) {
  fn close(refocus : Bool) -> (@cmd.Cmd, Model) {
    (
      if refocus {
        rename.focus_title()
      } else {
        @cmd.none
      },
      { ..self, conversation_rename: None, },
    )
  }

  let title = rename.draft.trim()
  match edit {
    // The host's answer must not pull focus back once the user has moved on.
    Left if rename.saving =>
      (
        @cmd.none,
        { ..self, conversation_rename: Some({ ..rename, focus_left: true, }), },
      )
    _ if rename.saving => (@cmd.none, self)
    Typed(draft) =>
      (@cmd.none, { ..self, conversation_rename: Some({ ..rename, draft, }), })
    Cancelled => close(true)
    Submitted | Left if title.is_empty() || title == rename.original.trim() =>
      close(edit is Submitted)
    Submitted | Left => {
      let saving = { ..rename, saving: true, focus_left: edit is Left, }
      if rename.id.source() is @conversation.CloudLive {
        guard self.cloud.user_id == Some(rename.id.channel()) &&
          self.cloud.can_edit(
            rename.id.conversation(),
            @cloud.Rename(title.to_owned()),
          ) else {
          return close(edit is Submitted)
        }
        return update_cloud(
          dispatch,
          @cloud.Edit(
            account=rename.id.channel(),
            session=rename.id.conversation(),
            edit=Rename(title.to_owned()),
          ),
          { ..self, conversation_rename: Some(saving), },
        )
      }
      (
        rename_conversation(dispatch, saving),
        { ..self, conversation_rename: Some(saving), },
      )
    }
  }
}

///|
/// The host answered a pending save: close the field. Focus goes back to the
/// row's title unless the user has already moved on.
fn Model::finish_conversation_rename(
  self : Model,
  rename : ConversationRename,
) -> (@cmd.Cmd, Model) {
  (
    if rename.focus_left {
      @cmd.none
    } else {
      rename.focus_title()
    },
    { ..self, conversation_rename: None, },
  )
}

///|
fn Model::fail_conversation_rename(
  self : Model,
  dispatch : @cmd.Emit[Msg],
  id : @conversation.Id,
  notice : NoticeMessage,
) -> (@cmd.Cmd, Model) {
  match self.conversation_rename {
    Some(rename) if rename.id == id => {
      let (focus, model) = self.finish_conversation_rename(rename)
      let (toast, model) = model.notify_notice(dispatch, notice)
      (@cmd.batch([focus, toast]), model)
    }
    _ => (@cmd.none, self)
  }
}

///|
fn rename_conversation(
  dispatch : @cmd.Emit[Msg],
  rename : ConversationRename,
) -> @cmd.Cmd {
  @cmd.custom_cmd(scheduler => {
    @js.Promise::from_async(() => {
      guard @interop.ChannelId::from_uri_authority(rename.id.channel())
        is Some(channel) else {
        scheduler.add(
          dispatch(
            ConversationRenameFailed(id=rename.id, message=UnavailableChannel),
          ),
        )
        return
      }
      let title = rename.draft.trim().to_owned()
      match rename.id.source() {
        @conversation.OpenSeekLive => {
          guard rename.id.root() is Some(workspace) else {
            scheduler.add(
              dispatch(
                ConversationRenameFailed(
                  id=rename.id,
                  message=UnavailableWorkspace,
                ),
              ),
            )
            return
          }
          let _ : @protocol.EmptyReply = @interop.bridge_request(
            channel,
            @commands.session_rename,
            { session: rename.id.conversation(), workspace, title, },
          ) catch {
            error => {
              scheduler.add(
                dispatch(
                  ConversationRenameFailed(
                    id=rename.id,
                    message=Bridge(@interop.bridge_problem(error)),
                  ),
                ),
              )
              return
            }
          }
        }
        @conversation.CodexLive => {
          let _ : @protocol.EmptyReply = @interop.codex_request(
            channel,
            @commands.codex_thread_rename,
            { thread_id: rename.id.conversation(), name: title, },
          ) catch {
            error => {
              scheduler.add(
                dispatch(
                  ConversationRenameFailed(
                    id=rename.id,
                    message=Bridge(@interop.bridge_problem(error)),
                  ),
                ),
              )
              return
            }
          }
        }
        _ => {
          scheduler.add(
            dispatch(
              ConversationRenameFailed(
                id=rename.id,
                message=UnsupportedConversation,
              ),
            ),
          )
          return
        }
      }
      scheduler.add(dispatch(ConversationRenameSucceeded(rename.id)))
    })
    |> ignore
  })
}
