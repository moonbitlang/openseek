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
fn PendingSkillAction::label(self : PendingSkillAction) -> UiMessage? {
  match self {
    Installing(..) => Some(Installing)
    Uninstalling(..) => Some(Removing)
    Updating(..) => Some(Updating)
    SettingEnabled(..) => None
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
        if target is Installed({ management: Fixed, .. }) {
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
fn builtin_badge(locale : @i18n.Locale) -> @html.Html {
  @html.span(class="skill-badge", ui(locale, Builtin))
}

///|
fn skill_footer(
  locale : @i18n.Locale,
  state : State,
  library : Library,
  entry : SkillEntry,
  emit : @cmd.Emit[Msg],
) -> @html.Html {
  let controls : Array[@html.Html] = []
  if entry.badge() is Some(badge) {
    controls.push(@html.span(class="skill-badge", ui(locale, badge)))
  }
  let pending = state.pending_action(library, entry.target())
  let progress = pending.bind(action => action.label())
  if entry.primary() is Some((label, message)) {
    controls.push(
      @rui.button(
        variant=Outline,
        class="skill-action",
        disabled=pending is Some(_),
        on_click=emit(message),
        ui(locale, progress.unwrap_or(label)),
      ),
    )
  } else if progress is Some(label) {
    controls.push(
      @html.span(attrs=@html.Attrs::build().role("status"), ui(locale, label)),
    )
  }
  @html.div(class="skill-footer", controls)
}
