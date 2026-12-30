///|
pub fn connection_dot(online : Bool, connecting~ : Bool = false) -> @html.Html {
  @html.span(
    class=if connecting {
      "host-connection-dot pending"
    } else if online {
      "host-connection-dot online"
    } else {
      "host-connection-dot"
    },
    attrs=@html.Attrs::build().aria_hidden("true"),
    "",
  )
}

///|
fn status_badge(online : Bool, connecting : Bool, label : String) -> @html.Html {
  @html.span(
    class="ssh-status",
    attrs=@html.Attrs::build().role("status").aria_label(label),
    title=label,
    [connection_dot(online, connecting~), @html.span(label)],
  )
}

///|
fn connection_button_view(
  locale : @i18n.Locale,
  id : String,
  online : Bool,
  connecting : Bool,
  has_error : Bool,
  show_enter_password : Bool,
  emit : @cmd.Emit[Msg],
  in_modal~ : Bool = false,
) -> @html.Html {
  if show_enter_password {
    return @rui.button(
      variant=Default,
      on_click=emit(OpenDetails(id)),
      copy(locale, EnterPassword),
    )
  }
  if online || (!connecting && !has_error) {
    return @html.span("")
  }
  @rui.button(
    variant=Outline,
    attrs=if in_modal {
      @html.Attrs::build().id("ssh-connection-action")
    } else {
      @html.Attrs::build()
    },
    on_click=emit(if connecting { Disconnect(id) } else { Connect(id) }),
    if connecting {
      copy(locale, CancelConnection)
    } else {
      copy(locale, RetryConnection)
    },
  )
}

///|
#derive(Eq)
priv struct SettingsHostRow {
  host : @protocol.SshProfile
  online : Bool
  phase : ConnectionPhase?
  error : String?
  needs_auth : Bool
}

///|
#derive(Eq)
priv struct SettingsProjection {
  rows : Array[SettingsHostRow]
  load_error : String?
}

///|
/// Remote -> SSH Hosts section rendered from a narrow `Eq`-cutoff projection
/// of `ssh` so modal typing, focus changes, and modal open/close never rebuild
/// the host list.
pub fn settings_section(
  ssh~ : Ssh,
  locale~ : @rabbita.Val[@i18n.Locale],
) -> @rabbita.Val[@html.Html] {
  let projected : @rabbita.Val[SettingsProjection] = ssh.model.map2(
    ssh.online_hosts,
    (model, online_hosts) => {
      rows: model.hosts.map(host => {
        host,
        online: online_hosts.get(host.id).unwrap_or(false),
        phase: model.connecting.get(host.id),
        error: model.host_errors.get(host.id),
        needs_auth: model.authentication.contains(host.id),
      }),
      load_error: model.load_error,
    },
  )
  projected.view2(locale, (section, locale) => {
    let rows : Array[@html.Html] = []
    for entry in section.rows {
      let host = entry.host
      let connecting = entry.phase is Some(_)
      rows.push(
        @html.div(class="ssh-host-row", [
          @html.div(class="ssh-host-icon", @icons.icon(@icons.icon_server)),
          @html.div(
            class="ssh-host-copy",
            [
              @html.button(
                class="ssh-host-title",
                on_click=ssh.open_details(host.id),
                host.display_label(),
              ),
              @html.div(class="ssh-host-address", host.connection_label()),
              status_badge(
                entry.online,
                connecting,
                format_connection_status(
                  locale,
                  entry.online,
                  entry.phase,
                  entry.error is Some(_),
                ),
              ),
              ..match entry.error {
                Some(error) =>
                  [@ui.inline_error(error, announce=Alert, verbatim=true)]
                None => []
              },
            ],
          ),
          @html.div(class="ssh-host-actions", [
            if entry.needs_auth {
              @rui.button(
                variant=Default,
                on_click=ssh.open_details(host.id),
                copy(locale, EnterPassword),
              )
            } else {
              @rui.button(
                variant=Secondary,
                disabled=connecting,
                on_click=ssh.select_host(host.id),
                copy(locale, AddProject),
              )
            },
            @html.button(
              class="ssh-more",
              title=copy(locale, ConnectionDetails),
              attrs=@html.Attrs::build().aria_label(
                copy(locale, HostConnectionDetails(host.display_label())),
              ),
              on_click=ssh.open_details(host.id),
              @icons.icon(@icons.icon_more),
            ),
          ]),
        ]),
      )
    }
    if rows.is_empty() {
      rows.push(@html.p(class="ssh-empty", copy(locale, NoHosts)))
    }
    rows.push(
      @html.div(class="ssh-settings-footer", [
        @rui.button(
          variant=Secondary,
          id="ssh-settings-add-host",
          on_click=ssh.open_add(),
          [@icons.icon(@icons.icon_add), @html.span(copy(locale, AddHost))],
        ),
        @html.span(copy(locale, ConnectionsLocal)),
      ]),
    )
    if section.load_error is Some(error) {
      rows.push(@ui.inline_error(error, announce=Alert, verbatim=true))
    }
    @ui.form_section(@settings.text(locale, SshHosts), rows)
  })
}

///|
#derive(Eq)
priv struct ContextBarProjection {
  id : String
  label : String
  online : Bool
  phase : ConnectionPhase?
  has_error : Bool
  show_enter_password : Bool
}

///|
/// Topbar SSH context pill projected strictly to the focused host so modal
/// edits and background hosts cut off cleanly via `Eq`.
pub fn context_bar(
  ssh~ : Ssh,
  locale~ : @rabbita.Val[@i18n.Locale],
  focused~ : @rabbita.Val[@interop.ChannelId],
) -> @rabbita.Val[@html.Html] {
  let projected : @rabbita.Val[ContextBarProjection?] = ssh.model.map3(
    ssh.online_hosts,
    focused,
    (model, online_hosts, focused) => {
      guard focused is Remote(id) && model.find_host(id) is Some(host) else {
        return None
      }
      Some({
        id,
        label: host.display_label(),
        online: online_hosts.get(id).unwrap_or(false),
        phase: model.connecting.get(id),
        has_error: model.host_errors.contains(id),
        show_enter_password: model.authentication.contains(id) &&
        model.visible_host() != Some(id),
      })
    },
  )
  projected.view2(locale, (bar, locale) => {
    guard bar is Some(bar) else { return @html.nothing }
    let connecting = bar.phase is Some(_)
    @html.div(
      class="ssh-context",
      [
        @html.button(
          class="ssh-context-host",
          title=bar.label,
          attrs=@html.Attrs::build().aria_label(bar.label),
          on_click=ssh.open_details(bar.id),
          [@icons.icon(@icons.icon_vm), @html.span(bar.label)],
        ),
        status_badge(
          bar.online,
          connecting,
          format_connection_status(locale, bar.online, bar.phase, bar.has_error),
        ),
        ..if !bar.online {
          [
            connection_button_view(
              locale,
              bar.id,
              bar.online,
              connecting,
              bar.has_error,
              bar.show_enter_password,
              ssh.emit,
            ),
          ]
        } else {
          []
        },
      ],
    )
  })
}

///|
#derive(Eq)
priv struct OnboardingProjection {
  online : Bool
  phase : ConnectionPhase?
  error : String?
}

///|
/// Offline onboarding status and error lines projected strictly to the focused
/// host so modal edits and unrelated hosts cut off cleanly via `Eq`.
pub fn onboarding_status(
  ssh~ : Ssh,
  locale~ : @rabbita.Val[@i18n.Locale],
  focused~ : @rabbita.Val[@interop.ChannelId],
  fallback~ : @rabbita.Val[String],
) -> @rabbita.Val[@html.Html] {
  let projected : @rabbita.Val[OnboardingProjection?] = ssh.model.map3(
    ssh.online_hosts,
    focused,
    (model, online_hosts, focused) => {
      guard focused is Remote(id) && model.has_host(id) else { return None }
      Some({
        online: online_hosts.get(id).unwrap_or(false),
        phase: model.connecting.get(id),
        error: model.host_errors.get(id),
      })
    },
  )
  projected.view3(locale, fallback, (status, locale, fallback) => {
    guard status is Some(status) else { return @html.p(fallback) }
    let nodes : Array[@html.Html] = [
      @html.p(
        format_connection_status(
          locale,
          status.online,
          status.phase,
          status.error is Some(_),
        ),
      ),
    ]
    if status.error is Some(error) {
      nodes.push(@ui.inline_error(error, announce=Alert, verbatim=true))
    }
    @html.fragment(nodes)
  })
}
