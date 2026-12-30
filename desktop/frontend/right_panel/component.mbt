///|
/// Durable dock, document, and browser data stays in its domain package. This
/// value is the complete read-only input needed to render the right panel.
struct Input {
  dock : @dock.DockState
  file_panel : @fileeditor.State
  preview : @preview.State
  annotation : @preview.Annotation
  file_ctx : @fileeditor.Ctx
  is_desktop : Bool
  share_files : Bool
  allow_github : Bool
  visible : Bool
  menu_open : Bool
  expanded : Bool
  reveal_label : String?
  github : @github.State
  // Session-scoped jobs, including retained history and the selected log.
  jobs : @jobs.State
  // Recorded workflow runs with current job progress.
  workflows : Array[@workflow.Run]
}

///|
pub impl Eq for Input with fn equal(self, other) {
  if physical_equal(self, other) {
    return true
  }
  let {
    dock,
    file_panel,
    preview,
    annotation,
    file_ctx,
    is_desktop,
    share_files,
    allow_github,
    visible,
    menu_open,
    expanded,
    reveal_label,
    github,
    jobs,
    workflows,
  } = self
  let {
    dock: other_dock,
    file_panel: other_file_panel,
    preview: other_preview,
    annotation: other_annotation,
    file_ctx: other_file_ctx,
    is_desktop: other_is_desktop,
    share_files: other_share_files,
    allow_github: other_allow_github,
    visible: other_visible,
    menu_open: other_menu_open,
    expanded: other_expanded,
    reveal_label: other_reveal_label,
    github: other_github,
    jobs: other_jobs,
    workflows: other_workflows,
  } = other
  visible == other_visible &&
  is_desktop == other_is_desktop &&
  share_files == other_share_files &&
  allow_github == other_allow_github &&
  menu_open == other_menu_open &&
  expanded == other_expanded &&
  reveal_label == other_reveal_label &&
  (physical_equal(dock, other_dock) || dock == other_dock) &&
  (
    physical_equal(file_panel, other_file_panel) ||
    file_panel == other_file_panel
  ) &&
  (physical_equal(preview, other_preview) || preview == other_preview) &&
  (
    physical_equal(annotation, other_annotation) ||
    annotation == other_annotation
  ) &&
  (physical_equal(file_ctx, other_file_ctx) || file_ctx == other_file_ctx) &&
  (physical_equal(github, other_github) || github == other_github) &&
  (physical_equal(jobs, other_jobs) || jobs == other_jobs) &&
  (physical_equal(workflows, other_workflows) || workflows == other_workflows)
}

///|
pub fn Input::Input(
  dock~ : @dock.DockState,
  file_panel~ : @fileeditor.State,
  preview~ : @preview.State,
  annotation~ : @preview.Annotation,
  file_ctx~ : @fileeditor.Ctx,
  is_desktop~ : Bool,
  share_files~ : Bool = true,
  allow_github~ : Bool = true,
  visible~ : Bool = false,
  menu_open~ : Bool,
  expanded~ : Bool,
  reveal_label~ : String?,
  github~ : @github.State,
  jobs~ : @jobs.State,
  workflows~ : Array[@workflow.Run],
) -> Input {
  {
    dock,
    file_panel,
    preview,
    annotation,
    file_ctx,
    is_desktop,
    share_files,
    allow_github,
    visible,
    menu_open,
    expanded,
    reveal_label,
    workflows,
    jobs,
    github,
  }
}

///|
/// Commands owned by other packages are supplied explicitly. The panel never
/// depends on the root application's Model or Msg types.
pub(all) struct Actions {
  dock : @cmd.Emit[@dock.Msg]
  file_editor : @cmd.Emit[@fileeditor.Msg]
  browser_tab : @cmd.Cmd
  search : @cmd.Cmd
  files : @cmd.Cmd
  review : @cmd.Cmd
  github : @cmd.Cmd
  github_events : @cmd.Emit[@github.Msg]
  open_link : (String) -> @cmd.Cmd
  jobs : @cmd.Cmd
  job_events : @cmd.Emit[@jobs.Msg]
  workflows : @cmd.Cmd
  // Open one subagent's transcript: the child's session id, as its row
  // carries it.
  open_child : (@interop.ConversationIdentity, String) -> @cmd.Cmd
  browser_annotation : @cmd.Emit[@preview.AnnotationMsg]
  browser_input : @cmd.Emit[String]
  browser_submit : @cmd.Cmd
  browser_back : @cmd.Cmd
  browser_forward : @cmd.Cmd
  browser_reload : @cmd.Cmd
  browser_open_external : @cmd.Cmd
  reveal_file : (String) -> @cmd.Cmd
  share_file : (String) -> @cmd.Cmd
  preview_file : (String) -> @cmd.Cmd
  toggle_menu : @cmd.Cmd
  toggle_expanded : @cmd.Cmd
  close_tabs : @cmd.Emit[@dock.CloseSelection]
  close_menu : @cmd.Cmd
  tab_menu_changed : @cmd.Emit[Bool]
}

///|
/// Panel data stays root-owned; the shared action menu owns only its ephemeral
/// opening and focus state, resolving tab commands from the latest input.
pub fn component(
  locale : @rabbita.Val[@i18n.Locale],
  input : @rabbita.Val[Input],
  actions : Actions,
  native_tabs~ : Bool = false,
) -> @rabbita.Val[@html.Html] {
  let semantic_review = input.map2(locale, (input, locale) => {
    @fileeditor.semantic_review_view(
      locale~,
      actions.file_editor,
      input.file_panel,
    )
  })
  let localized_input = input.map2(locale, (input, locale) => (input, locale))
  let resize_handles = @fileeditor.resize_handles(
    locale,
    input.map(input => input.file_panel),
    input.map(input => input.file_ctx),
  )
  if native_tabs {
    return localized_input.view3(semantic_review, resize_handles, (
      localized,
      review,
      handles,
    ) => {
      let (input, locale) = localized
      @html.div(
        class=input.editor_class(),
        attrs=@html.Attrs::build().tabindex(-1),
        input.file_views(locale, actions, review, handles),
      )
    })
  }
  @menu.root(
    id="tab-actions",
    close_on_resize=true,
    on_open_change=open => (actions.tab_menu_changed)(open),
    on_open_sub=close => {
      @dismiss.on_back("tab-actions-back", level=TopLayer, _ => close)
    },
    children=menu => {
      let target = menu.target()
      let definition = localized_input.map2(target, (localized, target) => {
        let (input, locale) = localized
        guard target is Some(target) else { return None }
        @dock.tab_menu(
          owner=input.file_ctx.owner,
          locale~,
          input.dock,
          target,
          actions.dock,
          actions.close_tabs,
        )
      })
      let tab_menu = @action_menu.content(menu, definition)
      localized_input.view5(semantic_review, tab_menu, resize_handles, target, (
        localized,
        semantic_review,
        tab_menu,
        resize_handles,
        target,
      ) => {
        let (input, locale) = localized
        panel_view(
          locale~,
          input,
          actions,
          semantic_review~,
          tab_menu~,
          menu~,
          target~,
          resize_handles~,
        )
      })
    },
  )
}
