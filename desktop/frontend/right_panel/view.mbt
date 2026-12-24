///|
/// The dock strip sits above the file breadcrumb and its permanent body hosts.
/// Child order is structural because Rabbita diffs by index; the viewer and
/// browser placeholders must not be re-keyed when the active tab changes.
fn panel_view(
  locale~ : @i18n.Locale = English,
  input : Input,
  actions : Actions,
  semantic_review~ : @html.Html = @html.nothing,
  tab_menu~ : @html.Html,
  menu~ : @menu.Menu[String],
  target~ : String?,
  resize_handles~ : @fileeditor.ResizeHandles = @fileeditor.ResizeHandles::empty(),
) -> @html.Html {
  let chips : Array[@dock.TabChip] = input.dock.tabs.map(tab => {
    match tab {
      File(path~) => {
        let (label, missing) = match input.file_panel.docs.get(path) {
          Some(doc) => (doc.name, doc.state is TabDeleted)
          None => (@resource.label(path), false)
        }
        let title = if path.scheme == "openseek-cloud-artifact" {
          let rel = path.path.strip_prefix("/").unwrap_or(path.path).to_owned()
          if rel.is_empty() {
            path.path
          } else {
            @workspace_file_ref.artifact_display_path(rel)
          }
        } else {
          path.path
        }
        { tab, label, title, missing, }
      }
      GitDiff(diff~) => {
        let short = @fileeditor.short_commit(diff.commit)
        {
          tab,
          label: "\{@fileeditor.basename(diff.path)} (\{short})",
          title: "\{diff.path.0} at \{diff.commit}",
          missing: false,
        }
      }
      Browser(id~) => {
        let (label, title) = match @preview.page(input.preview, id) {
          Some(page) => {
            let label = @preview.page_label(page, locale~)
            (label, page.url.unwrap_or(label))
          }
          None => (ui(locale, NewTab), ui(locale, NewTab))
        }
        { tab, label, title, missing: false, }
      }
      Github =>
        { tab, label: "GitHub", title: ui(locale, GithubHint), missing: false, }
      Jobs =>
        {
          tab,
          label: ui(locale, JobsLabel),
          title: ui(locale, JobsHint),
          missing: false,
        }
      Workflows =>
        {
          tab,
          label: ui(locale, WorkflowsLabel),
          title: ui(locale, WorkflowsHint),
          missing: false,
        }
      FilePicker => {
        let (label, title) = match input.file_panel.explorer_mode {
          ExplorerChanges => (ui(locale, ReviewChanges), ui(locale, ReviewHint))
          ExplorerSearch => (ui(locale, SearchLabel), ui(locale, SearchHint))
          ExplorerFiles => (ui(locale, OpenFile), ui(locale, OpenFileHint))
        }
        { tab, label, title, missing: false, }
      }
    }
  })
  let host_tools = input.file_ctx.owner.host() is Some(_)
  let launcher : @dock.LauncherActions = {
    // Browser tabs need this window's native views; a remote console has none.
    browser: if input.is_desktop {
      Some(@cmd.batch([actions.browser_tab, actions.close_menu]))
    } else {
      None
    },
    search: @cmd.batch([actions.search, actions.close_menu]),
    files: @cmd.batch([actions.files, actions.close_menu]),
    review: @cmd.batch([actions.review, actions.close_menu]),
    jobs: if host_tools || input.jobs.owner is Some(Cloud(_, _)) {
      Some(@cmd.batch([actions.jobs, actions.close_menu]))
    } else {
      None
    },
    github: if input.allow_github &&
      (host_tools || input.file_ctx.cloud_files is Some(_)) {
      Some(@cmd.batch([actions.github, actions.close_menu]))
    } else {
      None
    },
    workflows: if host_tools || input.file_ctx.cloud_files is Some(_) {
      Some(@cmd.batch([actions.workflows, actions.close_menu]))
    } else {
      None
    },
  }
  let active_page : @preview.PageState = match
    @dock.active_browser(input.dock) {
    Some(id) => @preview.page(input.preview, id).unwrap_or(blank_browser_page)
    None => blank_browser_page
  }
  let toolbar : @preview.ToolbarActions = {
    input: actions.browser_input,
    submit: actions.browser_submit,
    back: actions.browser_back,
    forward: actions.browser_forward,
    reload: actions.browser_reload,
    open_external: actions.browser_open_external,
    annotate: @preview.annotation_button(
      locale~,
      input.annotation,
      actions.browser_annotation,
    ),
  }
  @html.div(
    class=input.editor_class(),
    attrs=@html.Attrs::build().tabindex(-1),
    [
      resize_handles.editor,
      @dock.tabs_bar(
        tab_menu=menu,
        menu_target=target,
        owner=input.file_ctx.owner,
        locale~,
        actions.dock,
        input.dock,
        chips,
        launcher,
        visible=input.visible,
        menu_open=input.menu_open,
        expanded=input.expanded,
        toggle_menu=actions.toggle_menu,
        close_menu=actions.close_menu,
        close_tabs=actions.close_tabs,
        toggle_expanded=actions.toggle_expanded,
      ),
      ..input.file_views(locale, actions, semantic_review, resize_handles),
      @html.div(
        attrs=@html.Attrs::build()
          .class("browser-chrome")
          .on_keydown(event => {
            if event.key() == "Escape" &&
              !event.is_composing() &&
              !(input.annotation is Idle) {
              event.prevent_default()
              event.stop_propagation()
              (actions.browser_annotation)(Cancel)
            } else {
              @cmd.none
            }
          }),
        [
          @preview.toolbar_view(locale~, active_page, toolbar),
          @preview.failure_view(active_page),
          @preview.annotation_view(
            locale~,
            input.annotation,
            actions.browser_annotation,
          ),
          // A native page overlays this measured rectangle after navigation.
          @html.div(
            attrs=@html.Attrs::build().id("browser-pane").class("browser-pane"),
            ([] : Array[@html.Html]),
          ),
        ],
      ),
      @jobs.panel(locale~, input.jobs, actions.job_events),
      @workflow.panel(locale~, input.workflows, {
        open_child: child => (actions.open_child)(input.file_ctx.owner, child),
      }),
      @dock.launcher_pane(locale~, launcher),
      if input.allow_github {
        @github.panel(
          locale~,
          input.github,
          actions.github_events,
          actions.open_link,
        )
      } else {
        @html.nothing
      },
      tab_menu,
    ],
  )
}

///|
fn Input::editor_class(input : Input) -> String {
  let mode = match input.dock.active {
    None => "mode-launcher"
    Some(Browser(_)) => "mode-browser"
    Some(FilePicker) if input.file_panel.explorer_mode is ExplorerChanges =>
      "mode-picker mode-review"
    Some(FilePicker) if input.file_panel.explorer_mode is ExplorerSearch =>
      "mode-picker mode-search-picker"
    Some(FilePicker) => "mode-picker"
    Some(File(_)) => "mode-file"
    Some(GitDiff(_)) => "mode-history"
    Some(Jobs) => "mode-jobs"
    Some(Github) => "mode-github"
    Some(Workflows) => "mode-workflows"
  }
  @fileeditor.editor_classes(input.file_panel, input.file_ctx) + " " + mode
}

///|
fn Input::file_views(
  input : Input,
  locale : @i18n.Locale,
  actions : Actions,
  semantic_review : @html.Html,
  resize_handles : @fileeditor.ResizeHandles,
) -> Array[@html.Html] {
  [
    @fileeditor.breadcrumb_view(
      desktop=input.is_desktop,
      locale~,
      actions.file_editor,
      input.file_panel,
      input.file_ctx,
      preview=if input.file_ctx.can_preview_html(desktop=input.is_desktop) {
        input.file_ctx.active_file.map(path => {
          (actions.preview_file)(path.to_string())
        })
      } else {
        None
      },
      share=if input.share_files {
        input.file_ctx.active_file.map(path => {
          (actions.share_file)(path.to_string())
        })
      } else {
        None
      },
      reveal=match (input.reveal_label, input.file_ctx.active_file) {
        (Some(label), Some(path)) =>
          Some((label, (actions.reveal_file)(path.path)))
        _ => None
      },
    ),
    @fileeditor.body_view(
      locale~,
      actions.file_editor,
      input.file_panel,
      input.file_ctx,
      semantic_review~,
      resize_handles~,
    ),
  ]
}

///|
let blank_browser_page : @preview.PageState = {
  url: None,
  input: "",
  title: "",
  loading: false,
  failure: None,
  cloud_preview: false,
}
