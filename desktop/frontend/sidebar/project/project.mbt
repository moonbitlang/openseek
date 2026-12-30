///|
/// A project component key includes its source. Two sidebar sections may
/// point at the same directory, but they are independent UI branches and
/// must not share disclosure or preview state.
#derive(Debug, Eq, Hash)
pub(all) struct Id {
  source : String
  channel : String
  root : String
}

///|
pub fn Id::Id(source~ : String, channel~ : String, root~ : String) -> Id {
  { source, channel, root, }
}

///|
pub fn Id::source(self : Id) -> String {
  self.source
}

///|
pub fn Id::channel(self : Id) -> String {
  self.channel
}

///|
pub fn Id::root(self : Id) -> String {
  self.root
}

///|
/// The DOM child key for this project's branch.
pub fn Id::key(self : Id) -> String {
  "project:\{self.source}:\{self.channel}:\{self.root}"
}

///|
#derive(Debug, Eq)
pub(all) struct Host {
  name : String
  online : Bool
  ssh : Bool
}

///|
#derive(Debug, Eq)
pub(all) enum DropPlacement {
  Before
  After
}

///|
#derive(Debug, Eq)
pub(all) enum Kind {
  Workspace
  MissingWorkspace
  CloudProject
}

///|
#derive(Debug, Eq)
pub(all) struct Input {
  id : Id
  kind : Kind
  title : String
  label : String
  host : Host?
  // The active conversation's session id while this project holds the
  // focused chat; `None` otherwise. The value identifies the activation: a
  // fold made during one activation holds until a different one arrives.
  activation : String?
  can_start : Bool
  managed : Bool
  reorderable : Bool
  initial_folded : Bool
  conversations : Array[@conversation.Input]
}

///|
pub fn Input::id(self : Input) -> Id {
  self.id
}

///|
pub(all) struct Actions {
  new_conversation : (Id) -> @cmd.Cmd
  rename_cloud : (Id) -> @cmd.Cmd
  delete_cloud : (Id) -> @cmd.Cmd
  import_conversation : (Id) -> @cmd.Cmd
  open_settings : (Id) -> @cmd.Cmd
  detach : (Id) -> @cmd.Cmd
  host_details : (Id) -> @cmd.Cmd
  reorder : (Id, Id, DropPlacement) -> @cmd.Cmd
  set_folded : (Id, Bool) -> @cmd.Cmd
  conversation : @conversation.Actions
}

///|
/// Project focus owns disclosure at the slot, independently of the keyed
/// project branch and its compact preview.
pub(all) struct Focus {
  scope : String
  folded : @rabbita.Val[Bool]
  toggle : @cmd.Cmd
}

///|
/// A fold is stamped with the activation it was made under, so revealing is
/// edge-triggered without watching input transitions: only an activation
/// different from the stamped one forces the branch open. `Inherit` follows
/// `initial_folded` until the user explicitly toggles this project in the
/// current session.
#derive(Eq)
priv enum Fold {
  Inherit
  Open
  Folded(String?)
}

///|
fn Fold::effective(self : Fold, initial_folded : Bool) -> Fold {
  match self {
    Inherit => if initial_folded { Folded(None) } else { Open }
    _ => self
  }
}

///|
fn Fold::is_folded(
  self : Fold,
  activation : String?,
  initial_folded~ : Bool = false,
) -> Bool {
  guard self.effective(initial_folded) is Folded(during) else { return false }
  activation is None || activation == during
}

///|
fn Fold::toggle(
  self : Fold,
  activation : String?,
  initial_folded~ : Bool = false,
) -> Fold {
  if self.is_folded(activation, initial_folded~) {
    Open
  } else {
    Folded(activation)
  }
}

///|
fn overview_disclosure(
  input : @rabbita.Val[Input],
  actions : Actions,
) -> (@rabbita.Val[Bool], @cmd.Cmd) {
  let state_input = input.map(input => {
    (input.id, input.activation, input.initial_folded)
  })
  let (fold, toggle) = @rabbita.create_state_with_input(
    input=state_input,
    init=(_, _) => (Inherit, @cmd.none),
    update=(fold, state_input, _ : Unit, _) => {
      let (id, activation, initial_folded) = state_input
      let next = fold.toggle(activation, initial_folded~)
      let folded_now = next.is_folded(activation, initial_folded~)
      (next, (actions.set_folded)(id, folded_now))
    },
  )
  (
    fold.map2(state_input, (fold, state_input) => {
      fold.is_folded(state_input.1, initial_folded=state_input.2)
    }),
    toggle(()),
  )
}

///|
pub const PreviewLimit : Int32 = 5

///|
const PreviewStep : Int32 = 7

///|
/// A row the compact preview must not hide: the conversation on screen,
/// pinned conversations, and one whose title is being edited — a refresh can
/// reorder the list under the field.
fn stays_visible(row : @conversation.Input) -> Bool {
  row.active || row.pinned || row.rename is Some(_)
}

///|
/// Number of leading rows shown before `Show more`, preserving `limit`
/// unpinned slots even when five or more conversations are pinned at the top.
fn preview_cutoff(limit : Int32, rows : Array[@conversation.Input]) -> Int32 {
  let mut unpinned = 0
  let mut index = 0
  while index < rows.length() && unpinned < limit {
    if !rows[index].pinned {
      unpinned += 1
    }
    index += 1
  }
  index
}

///|
pub fn preview_visibility(
  limit : Int32,
  rows : Array[@conversation.Input],
) -> (Int32) -> Bool {
  let cutoff = preview_cutoff(limit, rows)
  index => index < cutoff || stays_visible(rows[index])
}

///|
/// Advance past seven conversations that are actually hidden. A row may
/// already be visible beyond the compact prefix (`stays_visible`); skipping
/// it here means one click still reveals seven new rows rather than six.
/// Keep the current limit if there is nothing to reveal.
pub fn next_preview_limit(
  current : Int32,
  rows : Array[@conversation.Input],
) -> Int32 {
  let mut budget = current
  let mut index = preview_cutoff(current, rows)
  let mut revealed = 0
  while index < rows.length() && revealed < PreviewStep {
    if !rows[index].pinned {
      budget += 1
    }
    if !stays_visible(rows[index]) {
      revealed += 1
    }
    index += 1
  }
  if revealed == 0 {
    current
  } else {
    budget
  }
}

///|
pub fn Input::menu_entries(
  self : Input,
  actions : Actions,
  locale~ : @i18n.Locale = English,
) -> Array[@action_menu.Entry] {
  if self.kind is CloudProject {
    return [
      Action({
        label: @messages.text(locale, RenameProject),
        title: "",
        icon: Some(@icons.icon(@icons.icon_rename)),
        enabled: true,
        destructive: false,
        command: (actions.rename_cloud)(self.id),
      }),
      Separator,
      Action({
        label: @messages.text(locale, DeleteProject),
        title: "",
        icon: Some(@icons.icon(@icons.icon_trash)),
        enabled: true,
        destructive: true,
        command: (actions.delete_cloud)(self.id),
      }),
    ]
  }
  [
    Action({
      label: @messages.text(locale, ImportConversation),
      title: "",
      icon: Some(@icons.icon(@icons.icon_chat_import)),
      enabled: !(self.kind is MissingWorkspace) &&
      (self.host is None || self.host is Some({ online: true, .. })),
      destructive: false,
      command: (actions.import_conversation)(self.id),
    }),
    Action({
      label: @messages.text(locale, WorkspaceSettings),
      title: @messages.text(locale, WorkspaceDefaults),
      icon: Some(@icons.icon(@icons.icon_settings_gear)),
      enabled: !(self.kind is MissingWorkspace),
      destructive: false,
      command: (actions.open_settings)(self.id),
    }),
    ..if self.host is Some({ ssh: true, .. }) {
      [
        @action_menu.Action({
          label: "Connection details",
          title: "Connection details",
          icon: Some(@icons.icon(@icons.icon_vm)),
          enabled: true,
          destructive: false,
          command: (actions.host_details)(self.id),
        }),
      ]
    } else {
      []
    },
    Separator,
    Action({
      label: @messages.text(locale, DetachProject),
      title: @messages.text(locale, DetachDescription),
      icon: Some(@icons.icon(@icons.icon_close)),
      enabled: true,
      destructive: false,
      command: (actions.detach)(self.id),
    }),
  ]
}

///|
pub fn disclosure_label(
  key : String,
  label : String,
  title : String,
  collapsed~ : Bool,
  toggle : @cmd.Cmd,
  channel? : String,
  leading_icon? : () -> @html.Html,
  missing_hint? : String,
) -> @html.Html {
  let attrs = @html.Attrs::build()
  let attrs = match channel {
    Some(channel) => attrs.data_set("channel", channel)
    None => attrs
  }
  let lead = match leading_icon {
    None => @html.nothing
    Some(icon) =>
      @html.span(
        class="workspace-lead-icon",
        attrs=@html.Attrs::build().aria_hidden("true"),
        [@icons.icon(icon)],
      )
  }
  @html.div(
    class="workspace-content",
    @html.button(
      class=if missing_hint is Some(_) {
        "workspace-disclosure missing"
      } else {
        "workspace-disclosure"
      },
      type_="button",
      title~,
      on_click=toggle,
      attrs=attrs
        .aria_expanded((!collapsed).to_string())
        .aria_controls(key + ":content")
        // Pointer disclosure should not pin the hover controls open.
        // Keyboard focus still reveals them for Tab navigation.
        .on_mousedown(event => {
          if event.get_button() == 0 {
            event.prevent_default()
            // Preserve click-away saving before folding makes the row inert.
            if @dom.document()
              .get_element_by_id(@conversation.RenameFieldId)
              .to_option()
              is Some(field) &&
              field.to_html_element() is Some(field) {
              field.blur()
            }
          }
          @cmd.none
        }),
      [
        lead,
        match missing_hint {
          None => @html.span(class="sidebar-label", label)
          Some(hint) =>
            @html.span(class="workspace-missing-label", [
              @html.span(class="sidebar-label", label),
              @html.span(class="sidebar-label workspace-missing-hint", hint),
            ])
        },
      ],
    ),
  )
}

///|
pub fn new_conversation_button(
  title : String,
  command : @cmd.Cmd,
  disabled~ : Bool = false,
) -> @html.Html {
  @html.button(
    class="row-archive",
    type_="button",
    title~,
    disabled~,
    on_click=command,
    attrs=@html.Attrs::build()
      .aria_label(title)
      .data_set("testid", "new-project-conversation"),
    @icons.icon(@icons.icon_add),
  )
}

///|
/// Keep rows mounted during the closing animation, but take them out of
/// pointer, keyboard and accessibility navigation as soon as it starts.
pub fn disclosure_branch(
  key : String,
  title : String,
  label : @html.Html,
  trailing : Array[@html.Html],
  rows : Map[String, @html.Html],
  collapsed~ : Bool,
  active~ : Bool = false,
  project_id? : Id,
  reorderable~ : Bool = false,
) -> @html.Html {
  let row_class = if active { "workspace-row active" } else { "workspace-row" }
  let branch_attrs = @html.Attrs::build()
  if project_id is Some(id) {
    ignore(
      branch_attrs
      .data_set("project-source", id.source)
      .data_set("project-channel", id.channel)
      .data_set("project-root", id.root),
    )
    if reorderable {
      ignore(branch_attrs.data_set("project-reorderable", "true"))
    }
  }
  // The shipped iPhone shell uses `sidebar-project` to identify project rows.
  @html.div(
    class=if collapsed {
      "sidebar-project sidebar-disclosure is-collapsed"
    } else {
      "sidebar-project sidebar-disclosure"
    },
    attrs=branch_attrs,
    [
      @html.div(class=row_class, title~, [
        label,
        if trailing.is_empty() {
          @html.nothing
        } else {
          @html.div(class="workspace-trailing", trailing)
        },
      ]),
      @html.div(
        id=key + ":content",
        class="sidebar-disclosure-content sidebar-conversation-list",
        attrs=@html.Attrs::build()
          .aria_hidden(collapsed.to_string())
          .inert(collapsed),
        rows,
      ),
    ],
  )
}

///|
/// The compact preview belongs to the keyed project row. In Project focus,
/// disclosure belongs to the slot so it survives a change of project.
/// Conversations stay mounted inside the branch while it animates closed.
pub fn component(
  menu~ : @menu.Menu[String],
  input : @rabbita.Val[Input],
  actions : Actions,
  locale : @rabbita.Val[@i18n.Locale],
  search : @rabbita.Val[@conversation.Search],
  focus? : Focus,
) -> @rabbita.Val[(String, @html.Html)] {
  let scope = focus.map(focus => focus.scope)
  let input = input.map(input => {
    ..input,
    // Only an edit in this copy of the row should expand the preview.
    conversations: input.conversations.map(row => {
      if row.rename is Some(rename) && rename.scope != scope {
        { ..row, rename: None, }
      } else {
        row
      }
    }),
  })
  let (folded, toggle) = match focus {
    Some(focus) => (focus.folded, focus.toggle)
    None => overview_disclosure(input, actions)
  }
  let (preview_limit, show_more) = @rabbita.create_state_with_input(
    input=input.map(input => input.conversations),
    init=(_, _) => (PreviewLimit, @cmd.none),
    update=(limit, rows, _ : Unit, _) => {
      (next_preview_limit(limit, rows), @cmd.none)
    },
  )
  let conversation_rows = @conversation.rows(
    input.map(input => input.conversations),
    actions.conversation,
    locale,
    search,
    scope?,
    menu~,
  )
  let expanded = input.map2(menu.target(), (project, target) => {
    target is Some(active) && active == project.id.key()
  })
  preview_limit.map7(
    input,
    folded,
    conversation_rows,
    locale,
    search,
    expanded,
    (limit, input, folded, conversation_rows, locale, search, expanded) => {
      let searching = !search.query.is_blank()
      let collapsed = !searching && folded
      let key = input.id.key()
      let trailing : Array[@html.Html] = []
      if input.host is Some(host) && !host.ssh {
        let status = if host.online { "Connected" } else { "Disconnected" }
        trailing.push(
          @html.span(
            class="workspace-host",
            title="\{host.name} · \{status}",
            [
              @html.span(class="workspace-host-name", host.name),
              @html.span(
                class=if host.online {
                  "workspace-host-status online"
                } else {
                  "workspace-host-status offline"
                },
                attrs=@html.Attrs::build().aria_label(status),
                "",
              ),
            ],
          ),
        )
      }
      let controls : Array[@html.Html] = []
      // Keep the action order aligned with the sidebar: menu first, new chat last.
      if input.managed {
        controls.push(
          @action_menu.row_button(
            menu,
            open=expanded,
            key,
            @messages.text(
              locale,
              if input.kind is CloudProject {
                MoreActions
              } else {
                WorkspaceActions
              },
            ),
            class="row-archive workspace-menu-button",
            @icons.icon(@icons.icon_more),
          ),
        )
      }
      let missing_hint = if input.kind is MissingWorkspace {
        Some(@messages.text(locale, ProjectDirectoryMissing))
      } else {
        None
      }
      let title = missing_hint.map_or(input.title, hint => {
        hint + " · " + input.title
      })
      if (input.can_start || missing_hint is Some(_)) && !searching {
        controls.push(
          new_conversation_button(
            @messages.text(locale, NewProjectConversation),
            if input.can_start {
              (actions.new_conversation)(input.id)
            } else {
              @cmd.none
            },
            disabled=!input.can_start,
          ),
        )
      }
      trailing.push(@html.div(class="workspace-actions", controls))
      let label = disclosure_label(
        key,
        input.label,
        title,
        missing_hint?,
        collapsed~,
        if searching {
          @cmd.none
        } else {
          toggle
        },
        channel=input.id.channel(),
        leading_icon=match input.kind {
          MissingWorkspace => @icons.icon_folder
          Workspace if input.host is Some({ ssh: true, .. }) => @icons.icon_vm
          Workspace if collapsed => @icons.icon_folder
          Workspace => @icons.icon_folder_opened
          CloudProject => @icons.icon_cloud
        },
      )
      let context = if input.managed {
        @action_menu.row_context(menu, key, open=expanded, label)
      } else {
        label
      }
      let rows : Map[String, @html.Html] = Map([])
      let visible = preview_visibility(limit, input.conversations)
      let mut hidden = false
      for index in 0..<conversation_rows.length() {
        if searching || visible(index) {
          let (key, row) = conversation_rows[index]
          rows[key] = row
        } else {
          hidden = true
        }
      }
      if hidden {
        rows[key + ":more"] = @html.button(
          class="project-show-more",
          type_="button",
          title=@messages.text(locale, ShowMoreChats),
          on_click=show_more(()),
          @messages.text(locale, ShowMore),
        )
      }
      (
        key,
        disclosure_branch(
          key,
          title,
          context,
          trailing,
          rows,
          collapsed~,
          active=input.activation is Some(_),
          project_id=input.id,
          reorderable=focus is None &&
            !searching &&
            input.managed &&
            input.reorderable,
        ),
      )
    },
  )
}
