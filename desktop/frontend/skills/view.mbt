// Everything the Skills page draws. Pure functions of `State` and `Input`,
// so the whole page can be rendered in a test from constant values.

///|
/// The list aggregates notices; a detail shows only its skill's operation
/// failures. Library loading errors apply to either view.
fn notice_messages(
  state : State,
  input : Input,
  target : PreviewTarget?,
) -> Array[String] {
  let nodes : Array[String] = []
  for notice in state.notices {
    let message = match notice {
      LibraryLoadFailed(message) => message
      BuiltinSyncFailed(library~, error~) => {
        guard library == input.library else { continue }
        let identity = error.registry.module_name
        if target is Some(target) {
          guard target.skill().registry is Some(registry) &&
            registry.module_name == identity else {
            continue
          }
        }
        "\{identity}: \{error.message}"
      }
      SkillActionFailed(operation~, message~) => {
        guard operation.library == input.library else { continue }
        guard target is Some(target) else {
          "\{operation.action.source()}: \{message}"
        }
        let belongs = match operation.identity {
          Registry(identity) =>
            target.skill().registry is Some(registry) &&
            registry.module_name == identity
          LibraryEntry(id) => target is Installed(item) && item.id == id
        }
        guard belongs else { continue }
        message
      }
    }
    nodes.push(message)
  }
  nodes
}

///|
fn notice_views(
  state : State,
  input : Input,
  target : PreviewTarget?,
) -> Array[@html.Html] {
  notice_messages(state, input, target).map(message => {
    @html.div(class="skills-notice danger", message)
  })
}

///|
fn PendingSkillAction::label(self : PendingSkillAction) -> UiMessage {
  match self {
    Installing(..) => Installing
    Uninstalling(..) => Removing
    Updating(..) => Updating
    SettingEnabled(enabled~, ..) => if enabled { Enabled } else { Disabled }
  }
}

///|
fn detail_page(
  locale~ : @i18n.Locale = English,
  state : State,
  input : Input,
) -> @html.Html {
  guard input.available() else { return @html.nothing }
  let (target, content) = match state.preview_for(input.library) {
    Empty => return @html.nothing
    Loading(target~, ..) =>
      (target, @html.div(class="skills-empty", ui(locale, LoadingDocument)))
    Ready(target~, content~) =>
      (
        target,
        @html.div(
          class="skill-preview-markdown msg-content markdown moonbit-viewer-markdown-content",
          @markdown.markdown_nodes(locale~, content.body),
        ),
      )
    Failed(target~, message~) =>
      (target, @html.div(class="skills-empty danger", message))
  }
  detail_shell(locale~, target, content, input, state)
}

///|
fn detail_shell(
  locale~ : @i18n.Locale = English,
  target : PreviewTarget,
  content : @html.Html,
  input : Input,
  state : State,
) -> @html.Html {
  let skill = target.skill()
  @html.div(class="skill-detail-page", [
    @html.div(class="skill-detail-header", [
      @html.div(class="skill-title", [
        @html.h2(skill.title()),
        if target is Installed({ builtin: true, .. }) {
          builtin_badge(locale)
        } else {
          @html.nothing
        },
      ]),
      @html.div(class="skill-detail-description", skill.description),
      @html.div(notice_views(state, input, Some(target))),
    ]),
    @html.div(class="skill-file-bar", [
      @html.span(class="skill-file-name", "SKILL.md"),
      match state.preview {
        Ready(content~, ..) =>
          @rui.button(
            variant=Outline,
            class="skill-copy-button",
            attrs=@html.Attrs::build().aria_label(ui(locale, CopyDocument)),
            on_click=copy_content(content.source),
            ui(locale, Copy),
          )
        Loading(..) =>
          @html.span(class="skill-file-status", ui(locale, Loading))
        _ => @html.nothing
      },
    ]),
    content,
  ])
}

///|
priv struct InstalledControls {
  status : @html.Html
  toggle : @html.Html
  menu : @html.Html
}

///|
fn installed_controls(
  locale : @i18n.Locale,
  state : State,
  library : Library,
  item : Installation,
  emit : @cmd.Emit[Msg],
  menu : @html.Html,
) -> InstalledControls {
  let enabled = item.enabled
  let label = ui(locale, if enabled { Enabled } else { Disabled })
  let identity = item.identity()
  let pending = identity.bind(registry => {
    state.pending_action(library, registry)
  })
  let enablement_locked = state.pending_enabled(library, item.id) ||
    pending.map_or(false, action => action.blocks_enablement())
  let toggle = if item.builtin {
    @html.nothing
  } else {
    @ui.switch_control(
      enabled~,
      label="\{item.skill.name}: \{label}",
      title=label,
      disabled=enablement_locked,
      on_click=emit(ToggleEnabled(item.id)),
    )
  }
  let menu = if identity is Some(_) && !item.builtin {
    if pending is Some(action) {
      @rui.button(
        variant=Ghost,
        size=IconXs,
        class="skill-menu-trigger skill-action",
        title=ui(locale, action.label()),
        disabled=true,
        attrs=@html.Attrs::build().aria_label(ui(locale, action.label())),
        icon(@icons.icon_more),
      )
    } else {
      menu
    }
  } else {
    @html.nothing
  }
  { status: installed_status(locale, state, library, item), toggle, menu, }
}

///|
fn builtin_badge(locale : @i18n.Locale) -> @html.Html {
  @html.span(class="skill-builtin-badge", ui(locale, Builtin))
}

///|
fn installed_status(
  locale : @i18n.Locale,
  state : State,
  library : Library,
  item : Installation,
) -> @html.Html {
  if item.builtin {
    return builtin_badge(locale)
  }
  guard item.identity() is Some(identity) else { return @html.nothing }
  if state.pending_action(library, identity) is Some(action) {
    return @html.span(
      class="skill-operation",
      attrs=@html.Attrs::build().role("status"),
      ui(locale, action.label()),
    )
  }
  guard state.update_candidate(library, item) is Some(_) else {
    return @html.nothing
  }
  @html.span(class="skill-update-badge", [
    icon(@icons.icon_arrow_up),
    @html.span(ui(locale, UpdateAvailable)),
  ])
}
