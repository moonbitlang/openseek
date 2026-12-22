///|
#derive(Debug, Eq)
pub(all) struct Account {
  login : String
  avatar : String
}

///|
#derive(Debug, Eq)
pub(all) enum AccountAction {
  SignIn(disabled~ : Bool)
  CancelSignIn(disabled~ : Bool)
  OpenSettings
}

///|
let sidebar_resize_spec : @resize_handle.Spec = @resize_handle.Spec(
  axis=Col,
  container=".app",
  edge=Start,
  property="--sidebar-width",
  min_px=220.0,
  max_px=480.0,
  reserve_px=360.0,
  unit=Rem(base_px=15.0),
)

///|
/// Host body-search state attached to the unified sidebar list.
#derive(Debug, Eq)
pub(all) struct SearchState {
  searching_bodies : Bool
  body_matches : Set[@conversation.Id]
  excerpts : Map[@conversation.Id, @conversation.SearchExcerpt]
  errors : Array[String]
  has_more : Bool
  coverage_note : String?
}

///|
pub fn SearchState::empty() -> SearchState {
  {
    searching_bodies: false,
    body_matches: Set([]),
    excerpts: Map([]),
    errors: [],
    has_more: false,
    coverage_note: None,
  }
}

///|
/// The complete plain input of the left sidebar component. Commands are kept
/// in `Actions`, so this value remains comparable and can drive incremental
/// Rabbita branches without embedding emitters in application data.
#derive(Debug, Eq)
pub(all) struct Input {
  search : @session_search.Model
  search_state : SearchState
  locale : @i18n.Locale
  tools : Array[Tool]
  notices : Array[String]
  sections : Array[@section.Input]
  update_label : String?
  update_enabled : Bool
  settings_active : Bool
  // Whether the page's relay publishes the apps the footer offers to
  // download, signed in or not.
  downloads : Bool
  account : Account?
  account_action : AccountAction
}

///|
pub(all) struct Actions {
  update : @cmd.Cmd
  search : @cmd.Emit[@session_search.Msg]
  open_schedules : @cmd.Cmd
  open_skills : @cmd.Cmd
  open_settings : @cmd.Cmd
  open_account : @cmd.Cmd
  sign_in : @cmd.Cmd
  cancel_sign_in : @cmd.Cmd
  open_downloads : @cmd.Cmd
  section : @section.Actions
}

///|
#derive(Eq)
priv struct RenderedList {
  tools : @html.Html
  content : @html.Html
}

///|
fn Actions::list_component(
  self : Actions,
  input : @rabbita.Val[Input],
  menu~ : @menu.Menu[String],
) -> @rabbita.Val[RenderedList] {
  let section_inputs = input.map(input => {
    let results = input.search_results()
    let query = input.search.query()
    let search : @conversation.Search = {
      query,
      selected: if query.is_blank() {
        None
      } else {
        results.get(input.search.selected(results.length()))
      },
      excerpts: if !query.is_blank() {
        input.search_state.excerpts
      } else {
        Map([])
      },
    }
    @vector.from_array(
      input.sections.map(section => (input.locale, section, search)),
    )
  })
  let section_rows = section_inputs.assoc_by(
    (_, section) => {
      @section.component(
        section.map(pair => pair.1),
        self.section,
        section.map(pair => pair.0),
        section.map(parts => parts.2),
        menu~,
      )
    },
    by=section => section.1.id,
  )
  input.map2(section_rows, (input, section_rows) => {
    // Sections key their own content rows; retain their DOM on reordering.
    let rows : Map[String, @html.Html] = Map([])
    let tools : Array[@html.Html] = []
    for section in section_rows {
      tools.push(section.tools)
      let (key, row) = section.row
      rows[key] = row
    }
    if !input.search.query().is_blank() {
      let state = input.search_state
      let results = input.search_results()
      if state.searching_bodies {
        rows["search:loading"] = @html.div(
          class="conversation-row placeholder sidebar-search-status loading",
          attrs=@html.Attrs::build().role("status").aria_live("polite"),
          @html.span(
            class="sidebar-label sidebar-notice",
            @messages.text(input.locale, SearchingMessages),
          ),
        )
      }
      if !state.errors.is_empty() {
        let detail = state.errors.join("; ")
        rows["search:error"] = @html.div(
          class="conversation-row placeholder sidebar-search-status error",
          attrs=@html.Attrs::build().role("alert"),
          @html.span(
            class="sidebar-label sidebar-notice",
            @messages.text(input.locale, BodySearchUnavailable) + ": " + detail,
          ),
        )
      }
      if results.is_empty() &&
        !state.searching_bodies &&
        state.errors.is_empty() {
        rows["search:empty"] = @html.div(
          class="conversation-row placeholder",
          @html.span(
            class="sidebar-label sidebar-notice",
            @messages.text(input.locale, NoMatchingConversations),
          ),
        )
      }
      if state.has_more {
        rows["search:more"] = @html.div(
          class="conversation-row placeholder sidebar-search-status more",
          @html.span(
            class="sidebar-label sidebar-notice",
            @messages.text(input.locale, SearchMoreMatches),
          ),
        )
      }
      if state.coverage_note is Some(note) {
        rows["search:coverage"] = @html.div(
          class="conversation-row placeholder sidebar-search-status coverage",
          @html.span(class="sidebar-label sidebar-notice", note),
        )
      }
    }
    {
      tools: @html.div(class="sidebar-list-tools", tools),
      content: @html.div(class="sidebar-list sidebar-work-list", rows),
    }
  })
}

///|
fn scroll_pane_attrs() -> @html.Attrs {
  let mut hide_timer : Int32? = None
  @html.Attrs::build()
  .data_set("auto-hide-scrollbar", "")
  .on_scroll(event => {
    guard event.current_target().to_option() is Some(target) &&
      target.to_element() is Some(pane) else {
      return @cmd.none
    }
    let window = @dom.window()
    if hide_timer is Some(timer) {
      window.clear_timeout(timer)
    }
    pane.set_attribute("data-scrolling", "")
    hide_timer = Some(
      window.set_timeout(
        () => {
          hide_timer = None
          pane.remove_attribute("data-scrolling")
        },
        500,
      ),
    )
    @cmd.none
  })
}

///|
#derive(Eq)
priv struct AccountMenu {
  locale : @i18n.Locale
  login : String?
  account_action : AccountAction
  update_label : String?
  update_enabled : Bool
  tools : Array[Tool]
  downloads : Bool
}

///|
fn account_menu_item(
  menu : @menu.Menu[Unit],
  id : String,
  label : String,
  icon : () -> @html.Html,
  command : @cmd.Cmd,
  disabled~ : Bool = false,
) -> @html.Html {
  @menu.item(
    menu~,
    on_select=command,
    disabled~,
    attrs=@html.Attrs::build().id("sidebar-menu-" + id),
    [@icons.icon(icon), @html.span(label)],
  )
}

///|
#derive(Debug, Eq)
pub(all) enum Tool {
  SettingsTool
  SkillsTool
  SchedulesTool
}

///|
pub fn Tool::id(self : Tool) -> String {
  match self {
    SettingsTool => "settings"
    SkillsTool => "skills"
    SchedulesTool => "scheduled"
  }
}

///|
pub fn Tool::title(self : Tool, locale : @i18n.Locale) -> String {
  @messages.text(
    locale,
    match self {
      SettingsTool => Settings
      SkillsTool => Skills
      SchedulesTool => Scheduled
    },
  )
}

///|
fn Tool::icon(self : Tool) -> () -> @html.Html {
  match self {
    SettingsTool => @icons.icon_settings_gear
    SkillsTool => @icons.icon_extensions
    SchedulesTool => @icons.icon_clockface
  }
}

///|
pub fn Tool::command(self : Tool, actions : Actions) -> @cmd.Cmd {
  match self {
    SettingsTool => actions.open_settings
    SkillsTool => actions.open_skills
    SchedulesTool => actions.open_schedules
  }
}

///|
fn Actions::account_menu_entries(
  self : Actions,
  menu_ctrl : @menu.Menu[Unit],
  menu : AccountMenu,
) -> @html.Html {
  let account_title = @settings.text(menu.locale, Account)
  let item = (id, label, icon, command) => {
    account_menu_item(menu_ctrl, id, label, icon, command)
  }
  let entries = []
  if menu.login is Some(login) {
    entries.push(@menu.label(class="sidebar-label", title=login, login))
  }
  for tool in menu.tools {
    entries.push(
      item(tool.id(), tool.title(menu.locale), tool.icon(), tool.command(self)),
    )
  }
  if menu.downloads {
    entries.push(
      item(
        "download",
        @messages.text(menu.locale, DownloadApps),
        @icons.icon_arrow_down,
        self.open_downloads,
      ),
    )
  }
  if menu.update_label is Some(label) {
    entries.push(
      account_menu_item(
        menu_ctrl,
        "update",
        label,
        @icons.icon_arrow_up,
        self.update,
        disabled=!menu.update_enabled,
      ),
    )
  }
  entries.push(@menu.separator())
  let (label, icon, command, disabled) = match menu.account_action {
    SignIn(disabled~) =>
      (
        @settings.text(menu.locale, SignIn),
        @icons.icon_account,
        self.sign_in,
        disabled,
      )
    CancelSignIn(disabled~) =>
      (
        @settings.text(menu.locale, CancelSignIn),
        @icons.icon_close,
        self.cancel_sign_in,
        disabled,
      )
    OpenSettings =>
      (account_title, @icons.icon_account, self.open_account, false)
  }
  entries.push(
    account_menu_item(menu_ctrl, "account", label, icon, command, disabled~),
  )
  @html.fragment(entries)
}

///|
/// Resolve only the open row, using the same scope as the rendered copy.
/// A conversation can appear in both Recent and the current project.
fn Input::row_menu(
  self : Input,
  target : String,
  actions : @section.Actions,
) -> @action_menu.Definition? {
  let locale = self.locale
  for section in self.sections {
    if target == section.id + "-add" &&
      section.header
      is Some(
        (_, Some({ intent: AddCloudProject(allow_github=true), .. } as action)),
      ) {
      return Some({
        label: action.title,
        entries: [
          Action({
            label: @messages.text(locale, NewBlankProject),
            title: "",
            icon: Some(@icons.icon(@icons.icon_new_folder)),
            enabled: !action.disabled,
            destructive: false,
            command: (actions.run)(action.intent),
          }),
          Action({
            label: @messages.text(locale, ImportGithub),
            title: "",
            icon: Some(@icons.icon(@icons.icon_github)),
            enabled: !action.disabled,
            destructive: false,
            command: (actions.run)(ImportGithubRepository),
          }),
        ],
      })
    }
    for entry in section.entries {
      let (scope, conversation_actions) = match entry {
        Project(project) => {
          if project.managed && project.id.key() == target {
            return Some({
              label: @messages.text(
                locale,
                if project.kind is CloudProject {
                  MoreActions
                } else {
                  WorkspaceActions
                },
              ),
              entries: project.menu_entries(actions.project, locale~),
            })
          }
          (section.project_row_scope, actions.project.conversation)
        }
        _ => (None, actions.conversation)
      }
      for row in entry.conversations() {
        if row.id.row_key(scope) == target {
          if row.rename is Some(rename) && rename.scope == scope {
            return None
          }
          return row
            .menu_entries(locale~, conversation_actions, scope?)
            .map(entries => {
              label: @messages.text(locale, ConversationActions),
              entries,
            })
        }
      }
    }
  }
  None
}

///|
/// Unified sidebar list sharing one action-menu surface. The menu owns its open
/// state and anchor; closed menus do not build commands or traverse the catalog.
pub fn component(
  input : @rabbita.Val[Input],
  actions : Actions,
  auto_hide_scrollbar~ : Bool,
) -> @rabbita.Val[@html.Html] {
  @menu.root(
    id="sidebar-row-menu",
    close_on_resize=true,
    on_open_sub=close => {
      @dismiss.on_back("sidebar-row-menu-back", level=TopLayer, _ => close)
    },
    children=menu => {
      let definition = input.map2(menu.target(), (input, target) => {
        target.bind(key => input.row_menu(key, actions.section))
      })
      let surface = @action_menu.content(menu, definition)
      let sidebar = sidebar_view(input, actions, menu~, auto_hide_scrollbar~)
      sidebar.view2(surface, (sidebar, surface) => {
        @html.fragment([sidebar, surface])
      })
    },
  )
}

///|
/// Renders the unified sidebar list, preserving keyed Project and Conversation
/// component state across updates and filtering.
fn sidebar_view(
  input : @rabbita.Val[Input],
  actions : Actions,
  menu~ : @menu.Menu[String],
  auto_hide_scrollbar~ : Bool,
) -> @rabbita.Val[@html.Html] {
  let list = actions.list_component(input, menu~)
  let scroll_attrs = if auto_hide_scrollbar {
    scroll_pane_attrs()
  } else {
    @html.Attrs::build()
  }
  let avatar = input
    .map(input => input.account.map_or("", account => account.avatar))
    .switch_by(
      src => {
        @rui.avatar_with_fallback(
          id="sidebar-account-avatar",
          src~,
          alt="",
          class="console-avatar",
          // The image has its own circular crop; the fallback glyph doesn't need one.
          style=["--rui-avatar-size:var(--icon-size);overflow:visible"],
          fallback_style=["background:transparent;color:inherit"],
          @icons.icon(@icons.icon_account),
        )
      },
      by=src => src,
    )
  // A download can update a menu label while the user is choosing an item.
  // Keeping one reactive `@menu.root` mounted updates entries in place without
  // tearing down the popover or preserving open state in a mutable `Ref`.
  let account_menu = input.map(input => AccountMenu::{
    locale: input.locale,
    login: input.account.map(account => account.login),
    account_action: input.account_action,
    update_label: input.update_label,
    update_enabled: input.update_enabled,
    tools: input.tools,
    downloads: input.downloads,
  })
  let trigger_id = "sidebar-account-menu-trigger"
  let menu = @menu.root(
    id="sidebar-account-menu",
    on_open_sub=close => {
      @dismiss.on_back("sidebar-account-menu-back", level=TopLayer, _ => close)
    },
    children=(m : @menu.Menu[Unit]) => {
      let trigger = account_menu.view2(m.is_anchored_to(trigger_id), (
        acct,
        open,
      ) => {
        let account_title = @settings.text(acct.locale, Account)
        @rui.button(
          variant=Ghost,
          id=trigger_id,
          slot="dropdown-menu-trigger",
          style=["font-size:var(--font-size-md)"],
          attrs=m.trigger_attrs(
            target=(),
            element_id=trigger_id,
            open~,
            side=Top,
            side_offset=6,
          ),
          on_click=m.toggle(
            target=(),
            element_id=trigger_id,
            side=Top,
            side_offset=6,
          ),
          [
            @html.span(
              class="sidebar-label",
              acct.login.unwrap_or(account_title),
            ),
            @icons.icon(@icons.icon_chevron_down),
          ],
        )
      })
      let surface = @menu.content(
        menu=m,
        aria_label=account_menu.map(acct => @settings.text(acct.locale, Account)),
        class="sidebar-account-menu",
        style=["font-size:var(--font-size-md)"],
        children=_ => {
          account_menu.view(acct => actions.account_menu_entries(m, acct))
        },
      )
      trigger.view2(surface, (t, s) => @html.fragment([t, s]))
    },
  )
  let menu = menu.map2(avatar, (menu, avatar) => {
    @html.div(class="sidebar-account-control", [
      menu,
      @html.span(
        class="sidebar-account-avatar",
        attrs=@html.Attrs::build().aria_hidden("true"),
        avatar,
      ),
    ])
  })
  let resize_handle = @resize_handle.resize_handle(
    spec=@rabbita.Val::constant(sidebar_resize_spec),
    class=@rabbita.Val::constant("resize-handle sidebar-resize-handle"),
  )
  input.map4(list, menu, resize_handle, (input, list, menu, resize_handle) => {
    let rows : Map[String, @html.Html] = Map([])
    for index, notice in input.notices {
      rows["notice:\{index}"] = @html.div(
        class="conversation-row placeholder",
        [@html.span(class="sidebar-label sidebar-notice", title=notice, notice)],
      )
    }
    let settings_title = @messages.text(input.locale, Settings)
    @html.aside([
      // The leading edge stays clear for the shell-owned fixed toggle and
      // native window controls.
      @html.div(class="sidebar-header", @html.nothing),
      @html.div(class="sidebar-tools", [
        input.search.view(input.locale, actions.search),
        list.tools,
      ]),
      @html.div(class="sidebar-main", attrs=scroll_attrs, [
        if input.notices.is_empty() {
          @html.nothing
        } else {
          @html.div(class="sidebar-list", rows)
        },
        list.content,
      ]),
      @html.div(class="sidebar-footer", [
        menu,
        @rui.button(
          variant=Ghost,
          size=Icon,
          class=if input.settings_active {
            "sidebar-settings active"
          } else {
            "sidebar-settings"
          },
          title=settings_title,
          attrs=@html.Attrs::build().aria_label(settings_title),
          on_click=actions.open_settings,
          @icons.icon(@icons.icon_settings_gear),
        ),
      ]),
      // Grab strip for drag-to-resize. Absolutely positioned, so it is not a
      // grid item and never disturbs the aside's rows.
      resize_handle,
    ])
  })
}
