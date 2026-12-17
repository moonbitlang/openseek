///|
fn notice(
  form : @mobile_shell.Form[Msg],
  id : String,
  title : String,
  detail~ : String = "",
  actions~ : Array[Json] = [],
) -> Unit {
  form.items.push({
    "kind": "notice",
    "id": id,
    "title": title,
    "detail": detail,
    "actions": actions,
  })
}

///|
fn notice_button(
  form : @mobile_shell.Form[Msg],
  id : String,
  label : String,
  action : Action,
  enabled~ : Bool = true,
  danger~ : Bool = false,
) -> Json {
  form.control(id, label, native_action(action), enabled~, danger~)
}

///|
fn ContextComponent::native_notice(
  self : ContextComponent,
  form : @mobile_shell.Form[Msg],
  locale : @i18n.Locale,
  identity : Identity,
) -> Unit {
  match self {
    ConnectionBanner(device_name~) =>
      if device_name is Some(name) {
        notice(form, "connection", dynamic_text(locale, DReconnecting(name)))
      }
    SubrunDock(lanes~) =>
      for lane in lanes {
        let (steps, activity) = @subrun.detail_cells(lane)
        let detail = [steps, activity].filter_map(text => text).join(" · ")
        notice(
          form,
          "subrun:" + lane.id,
          "\{lane.kind} \{lane.id} · \{lane.label}",
          detail~,
        )
      }
    ApiSetupNotice(text~) =>
      notice(form, "setup", text, actions=[
        notice_button(
          form,
          "setup",
          ui(locale, SetupLabel),
          ApiSetupRequested(identity~),
        ),
      ])
    BalanceNotice(text~, button=label) =>
      notice(form, "balance", text, actions=[
        notice_button(form, "balance", label, ApiSetupRequested(identity~)),
      ])
    MoonBit365PrivacyNotice =>
      notice(form, "privacy", ui(locale, MoonBit365PrivacyNoticeText), actions=[
        notice_button(
          form,
          "privacy:settings",
          ui(locale, SwitchProviderLabel),
          MoonBit365PrivacySettingsRequested(identity~),
        ),
        notice_button(
          form,
          "privacy:dismiss",
          ui(locale, GotItLabel),
          MoonBit365PrivacyDismissed(identity~),
        ),
      ])
    ApprovalRequest(question) => {
      let message = question.tool_name == "session.send"
      let mut title = if message {
        question.message_title(locale)
      } else {
        "\{question.tool_name} · \{question.detail}"
      }
      let actions = []
      if question.answered {
        title = title + " · " + ui(locale, SendingLabel)
      } else {
        actions.push(
          notice_button(
            form,
            "deny",
            ui(locale, if message { CancelLabel } else { DenyLabel }),
            ApprovalAnswered(identity~, id=question.id, allow=false),
            danger=true,
          ),
        )
        actions.push(
          notice_button(
            form,
            "allow",
            ui(locale, if message { SendLabel } else { AllowOnce }),
            ApprovalAnswered(identity~, id=question.id, allow=true),
          ),
        )
      }
      form.items.push({
        "kind": "notice",
        "id": "request:" + question.id,
        "title": title,
        "detail": question.body.unwrap_or(""),
        "actions": actions,
        "approval": {
          "message": message,
          "summary": question.detail,
          "sending": question.answered,
        },
      })
    }
    PendingSteerPanel(items~) =>
      for item in items {
        notice(
          form,
          "steer:" + item.id,
          ui(locale, SteerLabel),
          detail=item.content,
        )
      }
    QueuedInputPanel(items~, enabled~) =>
      for item in items {
        let key = "queue:" + item.id
        let actions = []
        let label = match item.state {
          Queueing => "queueing…"
          Queued(editing~, interactive~, steer_available~) => {
            if interactive {
              actions.push(
                notice_button(
                  form,
                  key + ":steer",
                  ui(locale, SteerLabel),
                  QueuedInputSteerRequested(identity~, id=item.id),
                  enabled=enabled && steer_available,
                ),
              )
              actions.push(
                notice_button(
                  form,
                  key + ":edit",
                  ui(locale, if editing { EditingLabel } else { EditLabel }),
                  QueuedInputEditRequested(identity~, id=item.id),
                  enabled~,
                ),
              )
              actions.push(
                notice_button(
                  form,
                  key + ":delete",
                  ui(locale, DeleteLabel),
                  QueuedInputDeleteRequested(identity~, id=item.id),
                  enabled~,
                  danger=true,
                ),
              )
            }
            ui(locale, if interactive { QueuedLabel } else { QueuedResume })
          }
        }
        notice(form, key, label, detail=item.content, actions~)
      }
    ShellCommandsRunning(commands~) =>
      for index, command in commands {
        let key = "terminal:\{index}"
        notice(form, key, ui(locale, ShellRunning), detail="$ \{command}", actions=[
          notice_button(
            form,
            key,
            ui(locale, ShellShowTerminal),
            ShellTerminalRequested(identity~, index~),
          ),
        ])
      }
    CompactionNotice(queued~) =>
      notice(
        form,
        "compaction",
        ui(locale, if queued { CompactionQueued } else { CompactingContext }),
      )
    CompactionFailure(reason~, retry_available~) =>
      notice(
        form,
        "compaction-failed",
        ui(locale, CompactionFailedLabel),
        detail=reason,
        actions=if retry_available {
          [
            notice_button(
              form,
              "retry-compaction",
              ui(locale, RetryCompactionLabel),
              CompactionRetryRequested(identity~),
            ),
          ]
        } else {
          []
        },
      )
    ContextYieldNotice(continue_available~) =>
      notice(
        form,
        "yield",
        ui(locale, ContextYieldHint),
        actions=if continue_available {
          [
            notice_button(
              form,
              "continue",
              ui(locale, ContinueLabel),
              ContextContinueRequested(identity~),
            ),
          ]
        } else {
          []
        },
      )
    WorktreePlacementNotice =>
      notice(form, "placement", ui(locale, WaitingPlacement), actions=[
        notice_button(
          form,
          "retry",
          ui(locale, RetryLabel),
          WorktreePlacementRetried(identity~),
        ),
      ])
    MissingWorktreeNoticeComponent(item) =>
      notice(
        form,
        "missing",
        dynamic_text(locale, DMissingWorktree(item.name)),
        actions=[
          notice_button(
            form,
            "rebuild",
            ui(locale, RebuildLabel),
            MissingWorktreeRebuildRequested(identity~),
          ),
          notice_button(
            form,
            "archive",
            dynamic_text(locale, DArchiveLabel(item.conversation_noun)),
            MissingWorktreeArchiveRequested(identity~),
            danger=true,
          ),
        ],
      )
  }
}

///|
fn NativeControls::chip(
  self : NativeControls,
  form : @mobile_shell.Form[Msg],
  key : String,
  label : String,
  remove : Msg,
  open? : Msg,
  image? : Int32,
  changes? : Array[Json],
) -> Unit {
  form.items.push({
    "kind": "chip",
    "id": key,
    "title": label,
    "changes": changes.map_or(Json::null(), ToJson::to_json),
    "image": image.map_or(Json::null(), ToJson::to_json),
    "open": open.map_or(Json::null(), msg => {
      form.control(key, label, msg, enabled=!self.disabled)
    }),
    "remove": form.control(
      key + ":remove",
      ui(self.locale, RemovePrefix) + label,
      remove,
      enabled=!self.disabled,
    ),
  })
}

///|
fn NativeControls::tray(
  self : NativeControls,
  form : @mobile_shell.Form[Msg],
) -> Unit {
  let locale = self.locale
  let identity = self.identity
  for index, mention in self.mentions {
    if mention.ref_ is @mention_context.ReviewChanges(_) {
      continue
    }
    let jump = if @mention_context.target(mention.ref_) is Some(_) ||
      mention.ref_ is @mention_context.SemanticSearch(_) {
      Some(MentionJumped(index))
    } else {
      None
    }
    self.chip(
      form,
      "mention:\{index}",
      @mention_context.label(mention.ref_),
      MentionRemoved(index),
      open?=jump,
    )
  }
  let changes = @mention_context.review_changes(
    self.mentions.map(mention => mention.ref_),
  )
  if !changes.is_empty() {
    let rows : Array[Json] = []
    for selection in changes {
      for excerpt in selection.excerpts {
        let single = { ..selection, excerpts: [excerpt], }
        let label = selection.source.file +
          " · " +
          @review_changes.excerpt_label(locale, excerpt)
        let key = "changes:\{rows.length()}"
        let lines = []
        for line in excerpt.original {
          lines.push("− \{line.number}  \{line.text}")
        }
        for line in excerpt.modified {
          lines.push("+ \{line.number}  \{line.text}")
        }
        rows.push({
          "open": form.control(key, label, ChangesOpened(single)),
          "remove": form.control(
            key + ":remove",
            ui(locale, RemoveLabel),
            ChangesRemoved([single]),
            enabled=!self.disabled,
          ),
          "detail": lines.join("\n"),
        })
      }
    }
    self.chip(
      form,
      "changes",
      @review_changes.changes_label(locale, changes),
      ChangesRemoved(changes),
      changes=rows,
    )
  }
  if self.reading {
    notice(form, "reading", ui(locale, ReadingImages))
  }
  if self.image_error is Some(message) {
    notice(form, "imageError", message)
  }
  for (id, root, phase) in self.attachments {
    let key = "attachment:\{id}"
    let cancel = AttachmentCancelled(identity, root, id)
    match phase {
      AttachmentStaged(name~) => self.chip(form, key, name, cancel)
      AttachmentConfirming(name~) =>
        notice(form, key, name, detail=ui(locale, UploadAttachmentQuestion), actions=[
          form.control(
            key + ":upload",
            ui(locale, UploadAttachment),
            AttachmentConfirmed(identity, root, id),
          ),
          form.control(key + ":cancel", ui(locale, CancelAttachment), cancel),
        ])
      AttachmentPreparing | AttachmentImporting =>
        notice(form, key, ui(locale, PreparingAttachment))
    }
  }
  for index, image in self.images {
    self.chip(
      form,
      "image:\{index}",
      image.name,
      ImageRemoved(index),
      image=index,
    )
  }
}
