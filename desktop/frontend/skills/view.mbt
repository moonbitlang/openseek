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
          let belongs = match target {
            Market(item) => item.identity() == identity
            Installed(item) => item.identity() == Some(identity)
          }
          guard belongs else { continue }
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
            match target {
              Market(item) => item.identity() == identity
              Installed(item) => item.identity() == Some(identity)
            }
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
    Ready(target~, content~) => (target, skill_document_view(locale~, content))
    Failed(target~, message~) =>
      (target, @html.div(class="skills-empty danger", message))
  }
  detail_shell(locale~, target, content, input, state)
}

///|
fn skill_document_view(
  locale~ : @i18n.Locale = English,
  source : String,
) -> @html.Html {
  let document = parse_skill_document(source)
  let nodes : Array[@html.Html] = []
  if !document.metadata.is_empty() {
    let rows = document.metadata.map(entry => {
      let (key, value) = entry
      @html.tr([@html.th(key), @html.td(value)])
    })
    nodes.push(
      @html.div(class="skill-metadata", [
        @html.div(class="skill-metadata-title", ui(locale, Metadata)),
        @html.div(class="skill-metadata-scroll", [
          @html.table(class="skill-metadata-table", rows),
        ]),
      ]),
    )
  }
  nodes.push(
    @html.div(
      class="skill-preview-markdown msg-content markdown moonbit-viewer-markdown-content",
      @markdown.markdown_nodes(locale~, document.body),
    ),
  )
  @html.div(nodes)
}

///|
fn detail_shell(
  locale~ : @i18n.Locale = English,
  target : PreviewTarget,
  content : @html.Html,
  input : Input,
  state : State,
) -> @html.Html {
  @html.div(class="skill-detail-page", [
    @html.div(class="skill-detail-header", [
      @html.div(class="skill-title", [
        @html.h2(preview_title(target)),
        if target is Installed(item) {
          builtin_badge(locale, item)
        } else {
          @html.nothing
        },
      ]),
      match target {
        Market(item) =>
          @html.div(class="skill-detail-description", item.description)
        Installed(item) =>
          @html.div(class="skill-detail-description", item.description)
      },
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
            on_click=copy_content(content),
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
fn preview_title(target : PreviewTarget) -> String {
  match target {
    Market(item) => source_label(item)
    Installed(item) =>
      if item.registry is Some(_) && !item.source.is_empty() {
        item.source
      } else {
        item.name
      }
  }
}

///|
/// Whether a skill row survives the page's search filter: a blank query
/// keeps everything, otherwise any listed field must contain it
/// (case-insensitive).
fn matches(query : String, fields : Array[String]) -> Bool {
  let query = query.trim().to_lower()
  query.is_empty() || fields.any(field => field.to_lower().contains(query))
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
  item : InstalledItem,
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
      label="\{item.name}: \{label}",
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
fn builtin_badge(locale : @i18n.Locale, item : InstalledItem) -> @html.Html {
  if item.builtin {
    @html.span(class="skill-builtin-badge", ui(locale, Builtin))
  } else {
    @html.nothing
  }
}

///|
fn installed_status(
  locale : @i18n.Locale,
  state : State,
  library : Library,
  item : InstalledItem,
) -> @html.Html {
  guard item.identity() is Some(identity) else { return @html.nothing }
  if state.pending_action(library, identity) is Some(action) {
    return @html.span(
      class="skill-operation",
      attrs=@html.Attrs::build().role("status"),
      ui(locale, action.label()),
    )
  }
  guard !item.builtin && state.update_candidate(library, item) is Some(_) else {
    return @html.nothing
  }
  @html.span(class="skill-update-badge", [
    icon(@icons.icon_arrow_up),
    @html.span(ui(locale, UpdateAvailable)),
  ])
}
