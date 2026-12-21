///|
#derive(Eq)
priv struct NativeReview {
  slot : String
  generation : Int32
  changes : Array[@mention_context.ReviewChanges]
}

///|
priv enum InlineAction {
  ShowReview(String, Array[@mention_context.ReviewChanges])
  Dismiss
  Open(Msg)
}

///|
fn Model::inline_kind(self : Model, review : Bool) -> String? {
  if self.artifact_followup is Some(_) {
    Some("artifactFollowup")
  } else if self.cloud_subagents is Some(_) {
    Some("subagent")
  } else if self.select_menu is Some(ProjectMenu(..)) {
    Some("projectMenu")
  } else if review {
    Some("reviewChanges")
  } else {
    None
  }
}

///|
priv struct InlineSnapshot {
  fields : Map[String, Json]
  form : @mobile_shell.Form[InlineAction]
}

///|
fn Model::inline_snapshot(
  self : Model,
  review : NativeReview?,
) -> InlineSnapshot? {
  guard self.inline_kind(review is Some(_)) is Some(kind) else { return None }
  let locale = self.locale
  let form : @mobile_shell.Form[InlineAction] = @mobile_shell.Form::new()
  let close = native_close(locale)
  let fields : Map[String, Json] = { "kind": Json::string(kind) }
  if self.artifact_followup is Some(followup) {
    let message = shell_text(locale, ArtifactFollowupDefaultTitle)
    fields["title"] = Json::string(
      if followup.title.is_empty() {
        message
      } else {
        followup.title
      },
    )
    fields["message"] = Json::string(
      followup.snapshot.map_or(message, snapshot => snapshot.title),
    )
    fields["prompt"] = Json::string(followup.prompt)
    fields["cancel"] = form.control(
      "cancel",
      shell_text(locale, CancelLabel),
      Open(ArtifactFollowupDismissed),
    )
    fields["confirm"] = form.control(
      "confirm",
      shell_text(locale, SendLabel),
      Open(ArtifactFollowupConfirmed),
      enabled=self.artifact_followup_target(followup.slot) ==
        Some(followup.identity),
    )
  } else if self.cloud_subagents is Some(page) {
    fields["title"] = Json::string(
      shell_text(locale, SubagentTranscripts) +
      " · " +
      @transcript.subrun_label(page.child).unwrap_or(page.child),
    )
    fields["close"] = form.control("close", close, Open(CloseCloudSubagents))
    fields["loading"] = Json::boolean(page.content is None)
    fields["error"] = match page.content {
      Some(Err(error)) => Json::string(error.text(locale))
      _ => Json::null()
    }
    let messages : Array[Json] = []
    if page.content is Some(Ok(items)) {
      for index, item in items {
        let (role, meta) = match item.kind {
          User(..) => ("user", "")
          Assistant(calls~, ..) =>
            ("assistant", calls.map(call => call.name).join(", "))
          Answer(_) => ("assistant", "")
          Failure(_) => ("system", "error")
          Notice(label~, ..) => ("system", label)
          Stopped(_) | Summary(_) => ("system", "")
          TurnEnd => continue
        }
        messages.push({
          "id": "\{index}",
          "role": role,
          "text": item.text().unwrap_or(""),
          "meta": meta,
        })
      }
    }
    fields["messages"] = Json::array(messages)
  } else if self.select_menu is Some(ProjectMenu(query~)) {
    fields["title"] = Json::string(
      tray_text(
        locale, "Choose project", "选择项目", "選擇專案", "プロジェクトを選択",
        "Elegir proyecto",
      ),
    )
    fields["query"] = Json::string(query)
    form.register_edit("query", value => Open(ProjectMenuQueryChanged(value)))
    fields["close"] = form.control("close", close, Open(CloseSelectMenu))
    fields["addProject"] = form.control(
      "add",
      shell_text(locale, AddProject),
      Open(AddProjectRequested),
    )
    let current = self.active_conversation().bind(conv => conv.project())
    let projects : Array[Json] = []
    let filter = query.trim().to_lower()
    for project in self.transcript_projects() {
      let path = project.root.path
      if !project.label.to_lower().contains(filter) &&
        !path.to_lower().contains(filter) {
        continue
      }
      let id = "select:" + path
      ignore(
        form.control(
          id,
          project.label,
          Open(ProjectMenuProjectChosen(project.root)),
        ),
      )
      projects.push({
        "id": id,
        "label": project.label,
        "detail": path,
        "selected": current == Some(project.root),
      })
    }
    fields["projects"] = Json::array(projects)
  } else if review is Some(page) {
    fields["title"] = Json::string(
      tray_text(
        locale, "Review selected changes", "查看所选更改", "檢視所選變更",
        "選択した変更をレビュー", "Revisar cambios seleccionados",
      ),
    )
    fields["close"] = form.control("close", close, Dismiss)
    let changes : Array[Json] = []
    for index, selection in page.changes {
      let id = index.to_string()
      let path = selection.source.file
      let detail = selection.excerpts
        .map(excerpt => {
          let lines = excerpt.original.map(line => "-" + line.text) +
            excerpt.modified.map(line => "+" + line.text)
          lines.join("\n")
        })
        .join("\n")
      changes.push({
        "id": id,
        "path": path,
        "detail": detail,
        "open": form.control(
          "open:" + id,
          path,
          Open(TranscriptReviewChangesOpened(slot=page.slot, selection~)),
        ),
      })
    }
    fields["changes"] = Json::array(changes)
  }
  Some({ fields, form, })
}

///|
priv suberror InlineUpdate {
  InlineUpdate(Model, NativeReview?)
}

///|
fn Model::inline_subscription(
  self : Model,
  review : NativeReview?,
  emit : @cmd.Emit[InlineAction],
  root : @cmd.Emit[Msg],
) -> @sub.Sub {
  @crash_page.until_crash(
    "native-inline-surfaces",
    InlineUpdate(self, review),
    (payload, scheduler) => {
      guard payload is InlineUpdate(initial, initial_review) else {
        return None
      }
      let mut current = initial
      let mut review = initial_review
      let mut active : (String, InlineSnapshot)? = None
      let mut visible = false
      fn refresh(replace : Bool) {
        guard visible && current.inline_snapshot(review) is Some(snapshot) else {
          if active is Some(_) {
            @mobile_shell.state(InlineSurfaces, Json::null())
          }
          active = None
          return
        }
        if !replace &&
          active is Some((_, previous)) &&
          previous.fields == snapshot.fields {
          return
        }
        let token = @repo_uuid.mint()
        active = Some((token, snapshot))
        let fields = snapshot.fields.copy()
        fields["token"] = Json::string(token)
        @mobile_shell.state(InlineSurfaces, Json::object(fields))
      }
      let stop = @mobile_shell.inline_surfaces.bind(
        (command, finish) => {
          match command {
            Quote(text) => {
              guard active is None &&
                @mobile_shell.conversation_exposed() &&
                current.screen is Chat &&
                current.navigation.phase is Active &&
                current.quote_screen() is Some(ChatQuote) &&
                current.composer_input().quote_target() is Some(identity) else {
                return false
              }
              scheduler.add(
                root(
                  ComposerReply({
                    identity,
                    content: @composer.Text(quote=Some(text), comment=""),
                    images: [],
                    send: false,
                    accepted: @cmd.custom_cmd(_ => finish(Completed)),
                    declined: @cmd.custom_cmd(_ => finish(Rejected)),
                  }),
                ),
              )
            }
            Control(control) => {
              guard active is Some((token, snapshot)) &&
                token == control.token &&
                snapshot.form.resolve(control.id, control.value) is Some(action) else {
                return false
              }
              match action {
                Open(msg) => {
                  let owner = current
                  scheduler.add(
                    root(
                      MobileAction(
                        model => {
                          active is Some((published, _)) &&
                          published == token &&
                          model.same_surface_owner(owner) &&
                          @mobile_shell.allows(InlineSurfaces)
                        },
                        msg,
                        result => {
                          if result is Completed && review is Some(_) {
                            scheduler.add(emit(Dismiss))
                          }
                          finish(result)
                        },
                      ),
                    ),
                  )
                }
                Dismiss => {
                  scheduler.add(emit(Dismiss))
                  finish(Completed)
                }
                ShowReview(_, _) => return false
              }
            }
          }
          true
        },
        on_visibility=shown => {
          visible = shown
          refresh(true)
        },
      )
      Some({
        unload: _ => {
          stop()
          visible = false
          refresh(true)
        },
        update_tagger: payload => {
          if payload is InlineUpdate(next, next_review) {
            let replace = !next.same_surface_owner(current) ||
              next_review != review ||
              current.artifact_followup != next.artifact_followup ||
              current.cloud_subagents_generation !=
              next.cloud_subagents_generation
            current = next
            review = next_review
            refresh(replace)
          }
        },
      })
    },
  )
}

///|
/// A review popover belongs to its transcript slot, not to the durable chat.
/// Keep it beside the root in the same store: Rabbita refreshes subscriptions
/// on messages to that store, not on changes to a child store's input.
fn create_shell_state(
  init~ : (@cmd.Emit[Msg]) -> (Model, @cmd.Cmd),
  update~ : (Model, Msg, @cmd.Emit[Msg]) -> (Model, @cmd.Cmd),
  subscriptions~ : (Model, @cmd.Emit[Msg]) -> @sub.Sub,
) -> (@rabbita.Val[Model], @cmd.Emit[Msg], @cmd.Emit[InlineAction]) {
  guard @mobile_shell.owns(InlineSurfaces) else {
    let (state, emit) = @rabbita.create_state_with_init(
      init~,
      update~,
      subscriptions~,
    )
    return (state, emit, @cmd.Emit(_ => @cmd.none))
  }
  fn root(emit : @cmd.Emit[InlineAction]) -> @cmd.Emit[Msg] {
    emit.map(msg => Open(msg))
  }
  let (state, emit) = @rabbita.create_state_with_init(
    init=emit => {
      let (model, cmd) = init(root(emit))
      ((model, (None : NativeReview?)), cmd)
    },
    update=(state, action, emit) => {
      let (model, review) = state
      match action {
        ShowReview(slot, changes) if model.transcript_slot().map(s => s.key()) ==
          Some(slot) =>
          (
            (
              model,
              Some({
                slot,
                generation: model.chat_navigation_generation,
                changes,
              }),
            ),
            @cmd.none,
          )
        Dismiss => ((model, None), @cmd.none)
        Open(msg) => {
          let (next, cmd) = update(model, msg, root(emit))
          let review = review.filter(page => {
            page.generation == next.chat_navigation_generation &&
            next.transcript_slot().map(s => s.key()) == Some(page.slot)
          })
          ((next, review), cmd)
        }
        _ => (state, @cmd.none)
      }
    },
    subscriptions=(state, emit) => {
      let (model, review) = state
      @sub.batch([
        model.mobile_presentation_subscription(review=review is Some(_)),
        model.inline_subscription(review, emit, root(emit)),
        subscriptions(model, root(emit)),
      ])
    },
  )
  (state.map(pair => pair.0), root(emit), emit)
}
