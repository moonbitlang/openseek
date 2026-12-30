// SSH modal surface consuming the opaque `Ssh` handle from `@ssh.create` and
// mounting through `ui/modal`, with a narrow `ModalProjection` cutoff so
// background hosts never rebuild the open modal.

///|
const DialogId = "ssh-modal"

///|
#derive(Eq)
priv struct ModalProjection {
  modal : ModalTarget
  subview : SubView
  command : String
  display_name : String
  busy : Bool
  modal_error : String?
  revealed : Bool
  host : @protocol.SshProfile?
  adding_host : String?
  visible_online : Bool
  visible_phase : ConnectionPhase?
  visible_auth : Authentication?
  visible_error : String?
}

///|
fn project_modal(
  model : Model,
  online_hosts : Map[String, Bool],
) -> ModalProjection? {
  guard model.modal is Some(modal) else { return None }
  let host = match modal {
    Details(id) => model.find_host(id)
    Add => None
  }
  let visible_id = model.visible_host()
  let visible_online = match visible_id {
    Some(id) => online_hosts.get(id).unwrap_or(false)
    None => false
  }
  let visible_phase = visible_id.bind(id => model.connecting.get(id))
  let visible_auth = visible_id.bind(id => model.authentication.get(id))
  let visible_error = visible_id.bind(id => model.host_errors.get(id))
  let revealed = model.active_auth_key() is Some(key) &&
    model.revealed_for == Some(key)
  Some({
    modal,
    subview: model.subview,
    command: model.command,
    display_name: model.display_name,
    busy: model.busy,
    modal_error: model.modal_error,
    revealed,
    host,
    adding_host: model.adding_host,
    visible_online,
    visible_phase,
    visible_auth,
    visible_error,
  })
}

///|
fn auth_region(
  locale : @i18n.Locale,
  emit : @cmd.Emit[Msg],
  revealed : Bool,
  auth : Authentication,
) -> @html.Html {
  let request = auth.request
  let confirm = request.kind == Confirm
  let label = match (request.kind, request.target) {
    (Password, Some(target)) => copy(locale, PasswordFor(target))
    (Passphrase, Some(target)) => copy(locale, PassphraseFor(target))
    _ => request.prompt
  }
  @html.form(
    class="ssh-auth",
    attrs=@html.Attrs::build().on_submit(event => {
      event.prevent_default()
      event.stop_propagation()
      emit(SubmitAuth)
    }),
    [
      @html.p(
        class="ssh-auth-heading",
        attrs=@html.Attrs::build().role("status"),
        if auth.submitting {
          copy(locale, Authenticating)
        } else if confirm {
          copy(locale, ConfirmIdentity)
        } else {
          copy(locale, AuthenticationRequired)
        },
      ),
      ..if request.retry {
        [@ui.inline_error(copy(locale, AuthenticationFailed), announce=Alert)]
      } else {
        []
      },
      ..if confirm {
        [@html.pre(class="ssh-output ssh-auth-prompt", request.prompt)]
      } else {
        [
          @html.node(
            "label",
            @html.Attrs::build().class("ssh-field").for_("ssh-auth-input"),
            [
              @html.span(class="ssh-auth-prompt", label),
              @html.div(class="ssh-secret", [
                @rui.input(
                  input_type=if revealed { Text } else { Password },
                  auto_complete="off",
                  attrs=@html.Attrs::build()
                    .id("ssh-auth-input")
                    .aria_label(label)
                    .data_set("focus-owner", "")
                    .disabled(auth.submitting),
                ),
                @rui.button(
                  variant=Outline,
                  disabled=auth.submitting,
                  attrs=@html.Attrs::build()
                    .aria_label(
                      if revealed {
                        copy(locale, HidePassword)
                      } else {
                        copy(locale, ShowPassword)
                      },
                    )
                    .aria_pressed(if revealed { "true" } else { "false" }),
                  on_click=emit(ToggleReveal),
                  if revealed {
                    copy(locale, Hide)
                  } else {
                    copy(locale, Show)
                  },
                ),
              ]),
            ],
          ),
          @html.p(class="ssh-help", copy(locale, SecretHelp)),
        ]
      },
      @html.div(class="ssh-auth-actions", [
        @rui.button(
          variant=Outline,
          on_click=emit(Close),
          copy(locale, CancelConnection),
        ),
        @rui.button(
          variant=Default,
          type_="submit",
          disabled=auth.submitting,
          attrs=@html.Attrs::build().id("ssh-auth-continue"),
          if auth.submitting {
            copy(locale, Authenticating)
          } else if confirm {
            copy(locale, Accept)
          } else if request.retry {
            copy(locale, TryAgain)
          } else {
            copy(locale, Continue)
          },
        ),
      ]),
      @html.p(class="ssh-auth-keys", copy(locale, AuthKeys)),
    ],
  )
}

///|
fn draft_profile(
  command : String,
  display_name : String,
  editing_id : String?,
) -> @protocol.SshProfile {
  {
    id: editing_id.unwrap_or(""),
    command,
    projects: None,
    display_name: if display_name.is_blank() {
      None
    } else {
      Some(display_name.trim().to_owned())
    },
  }
}

///|
fn modal_contents(
  modal~ : @modal.Modal,
  locale~ : @i18n.Locale,
  view : ModalProjection,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  let content : Array[@html.Html] = []
  let footer_nodes : Array[@html.Html] = []
  let mut title = copy(locale, AddHost)
  let is_editor = view.modal is Add || view.subview is Renaming(_)
  let visible_connecting = view.visible_phase is Some(_)
  if is_editor {
    let editing_id = match view.subview {
      Renaming(id) => Some(id)
      _ => None
    }
    let editing = editing_id is Some(_)
    let draft = draft_profile(view.command, view.display_name, editing_id)
    let pending = if editing { None } else { view.adding_host }
    let connecting = pending is Some(_) && visible_connecting
    if editing {
      title = copy(locale, RenameHost)
    }
    content.push(
      @html.p(
        class="ssh-subtitle",
        if editing {
          copy(locale, RenameHelp)
        } else {
          copy(locale, AddHostHelp)
        },
      ),
    )
    if !editing {
      content.push(
        @html.node(
          "label",
          @html.Attrs::build().class("ssh-field").for_("ssh-command"),
          [
            @html.span(copy(locale, SshCommand)),
            @rui.input(
              autofocus=true,
              value=view.command,
              placeholder="ssh -p 22 user@host",
              on_input=emit.map(value => CommandChanged(value)),
              attrs=@html.Attrs::build()
                .id("ssh-command")
                .aria_label(copy(locale, SshCommand))
                .data_set("focus-owner", "")
                .disabled(view.busy || pending is Some(_)),
            ),
          ],
        ),
      )
    }
    content.push(
      @html.node(
        "label",
        @html.Attrs::build().class("ssh-field").for_("ssh-display-name"),
        [
          @html.span(
            if editing {
              copy(locale, DisplayName)
            } else {
              copy(locale, OptionalDisplayName)
            },
          ),
          @rui.input(
            autofocus=editing,
            value=view.display_name,
            placeholder=draft.display_label(),
            on_input=emit.map(value => NameChanged(value)),
            attrs=@html.Attrs::build()
              .id("ssh-display-name")
              .aria_label(copy(locale, DisplayName))
              .data_set("focus-owner", "")
              .disabled(view.busy || pending is Some(_)),
          ),
        ],
      ),
    )
    content.push(
      @html.div(class="ssh-preview", [
        @icons.icon(@icons.icon_server),
        @html.div([
          @html.div(class="ssh-preview-title", draft.display_label()),
          @html.div(class="ssh-host-address", draft.connection_label()),
        ]),
        @html.small(copy(locale, Preview)),
      ]),
    )
    if !editing {
      content.push(@html.p(class="ssh-help", copy(locale, ConfigHelp)))
    }
    if pending is Some(_) && view.visible_auth is None {
      content.push(
        status_badge(
          view.visible_online,
          visible_connecting,
          format_connection_status(
            locale,
            view.visible_online,
            view.visible_phase,
            view.visible_error is Some(_),
          ),
        ),
      )
    }
    let shown_error = if editing {
      view.modal_error
    } else {
      match view.modal_error {
        Some(err) => Some(err)
        None => view.visible_error
      }
    }
    if shown_error is Some(error) {
      content.push(@ui.inline_error(error, announce=Alert, verbatim=true))
    }
    if pending is Some(_) && view.visible_auth is Some(auth) {
      content.push(auth_region(locale, emit, view.revealed, auth))
    } else {
      footer_nodes.push(
        @modal.footer([
          @rui.button(
            variant=Outline,
            disabled=view.busy,
            on_click=emit(Close),
            if connecting {
              copy(locale, CancelConnection)
            } else {
              copy(locale, Cancel)
            },
          ),
          @rui.button(
            variant=Default,
            disabled=view.busy || connecting || view.command.is_blank(),
            on_click=emit(
              match pending {
                Some(id) => Connect(id)
                None => Save
              },
            ),
            if view.busy {
              copy(locale, Saving)
            } else if connecting {
              copy(locale, Connecting)
            } else if pending is Some(_) {
              copy(locale, RetryConnection)
            } else if editing {
              copy(locale, SaveName)
            } else {
              copy(locale, AddAndConnect)
            },
          ),
        ]),
      )
    }
  } else if view.modal is Details(id) && view.host is Some(host) {
    title = host.display_label()
    content.push(
      @html.div(class="ssh-detail-identity", [
        @icons.icon(@icons.icon_server),
        @html.span(host.connection_label()),
      ]),
    )
    if view.visible_auth is None {
      content.push(
        status_badge(
          view.visible_online,
          visible_connecting,
          format_connection_status(
            locale,
            view.visible_online,
            view.visible_phase,
            view.visible_error is Some(_),
          ),
        ),
      )
    }
    content.push(
      @html.details(class="ssh-command-details", [
        @html.summary(copy(locale, ConnectionDetails)),
        @html.p(class="ssh-help", copy(locale, OriginalCommand)),
        @html.pre(host.command),
      ]),
    )
    let shown_error = match view.subview {
      ConfirmRemove(_) => view.modal_error
      _ =>
        match view.modal_error {
          Some(err) => Some(err)
          None => view.visible_error
        }
    }
    if shown_error is Some(error) {
      content.push(@ui.inline_error(error, announce=Alert, verbatim=true))
    }
    if view.subview == ConfirmRemove(id) {
      title = copy(locale, RemoveHostQuestion)
      content.push(@html.p(class="ssh-help", copy(locale, RemoveHostHelp)))
      footer_nodes.push(
        @modal.footer([
          @rui.button(
            variant=Outline,
            attrs=@html.Attrs::build().id("ssh-remove-cancel"),
            disabled=view.busy,
            on_click=emit(CancelRemove),
            copy(locale, Cancel),
          ),
          @rui.button(
            variant=Destructive,
            disabled=view.busy,
            on_click=emit(ConfirmRemove(id)),
            if view.busy {
              copy(locale, Removing)
            } else {
              copy(locale, RemoveHost)
            },
          ),
        ]),
      )
    } else if view.visible_auth is Some(auth) {
      content.push(auth_region(locale, emit, view.revealed, auth))
    } else if visible_connecting {
      footer_nodes.push(
        @modal.footer([
          connection_button_view(
            locale,
            id,
            view.visible_online,
            true,
            view.visible_error is Some(_),
            false,
            emit,
            in_modal=true,
          ),
        ]),
      )
    } else {
      footer_nodes.push(
        @modal.footer([
          @rui.button(
            variant=Outline,
            on_click=emit(StartRename),
            copy(locale, Rename),
          ),
          @rui.button(
            variant=Destructive,
            attrs=@html.Attrs::build().id("ssh-remove"),
            on_click=emit(StartRemove(id)),
            copy(locale, RemoveHost),
          ),
          connection_button_view(
            locale,
            id,
            view.visible_online,
            false,
            view.visible_error is Some(_),
            false,
            emit,
            in_modal=true,
          ),
          @rui.button(
            variant=Default,
            disabled=visible_connecting,
            on_click=emit(SelectHost(id)),
            copy(locale, AddProject),
          ),
        ]),
      )
    }
  }
  @html.fragment(
    [
      @modal.header([
        @modal.title(modal~, title),
        if !view.busy {
          @modal.close_button(
            modal~,
            aria_label=copy(locale, CloseDialog),
            title=copy(locale, CloseDialog),
            @icons.icon(@icons.icon_close),
          )
        } else {
          @html.nothing
        },
      ]),
      @html.div(content),
      ..footer_nodes,
    ],
  )
}

///|
fn initial_open_focus(view : ModalProjection) -> @cmd.Cmd {
  match view.modal {
    Add => focus_element("ssh-command")
    Details(_) =>
      if view.visible_auth is Some(_) {
        reset_auth_input()
      } else {
        focus_element(DialogId)
      }
  }
}

///|
/// Root SSH mount combining the SSH modal surface with the declarative
/// profile-load and offline-connect drivers created by `@ssh.create`.
///
/// Must be mounted unconditionally once at the application root (never gated
/// behind modal-open state) so declarative `local_ready_gen` and
/// `connection_request` changes keep triggering even while the modal is closed.
pub fn overlay(
  ssh~ : Ssh,
  locale~ : @rabbita.Val[@i18n.Locale],
  on_open_sub? : (@cmd.Cmd) -> @sub.Sub,
) -> @rabbita.Val[@html.Html] {
  let projected : @rabbita.Val[ModalProjection?] = ssh.model.map2(
    ssh.online_hosts,
    project_modal,
  )
  let close_on_escape = projected.map(opt => {
    match opt {
      Some(v) => !v.busy
      None => true
    }
  })
  let close_on_backdrop = projected.map(opt => {
    match opt {
      Some(v) => !v.busy && v.visible_phase is None
      None => true
    }
  })
  let modal_html = @modal.view(
    id=DialogId,
    target=projected,
    on_close=(ssh.emit)(Close),
    close_on_escape~,
    close_on_backdrop~,
    on_open_sub?,
    class="dialog-size-medium",
    children=(modal, open_view) => {
      let (focused, _) = @rabbita.create_state_with_input(
        input=open_view,
        init=(_, init_view) => ((), initial_open_focus(init_view)),
        update=(s, _, _ : Unit, _) => (s, @cmd.none),
      )
      let body = open_view.view2(locale, (view, locale) => {
        modal_contents(modal~, locale~, view, ssh.emit)
      })
      focused.map2(body, (_, html) => html)
    },
  )
  modal_html.map2(ssh.effects, (html, _) => html)
}
