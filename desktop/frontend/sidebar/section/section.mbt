///|
#derive(Debug, Eq)
pub(all) struct Placeholder {
  id : String
  label : String
  class_name : String
  nested : Bool
  action : Action?
}

///|
#derive(Debug, Eq)
pub(all) struct ConversationGroup {
  id : String
  label : String
  action : Action?
  conversations : Array[@conversation.Input]
}

///|
fn ConversationGroup::key(self : ConversationGroup) -> String {
  "section:\{self.id}:group"
}

///|
#derive(Debug, Eq)
pub(all) enum Entry {
  Project(@project.Input)
  Conversation(@conversation.Input)
  ConversationGroup(ConversationGroup)
  Placeholder(Placeholder)
}

///|
fn Entry::key(self : Entry) -> String {
  match self {
    Project(project) => project.id().key()
    Conversation(conversation) => conversation.id().key()
    ConversationGroup(group) => group.key()
    Placeholder(row) => "placeholder:\{row.id}"
  }
}

///|
fn Entry::kind(self : Entry) -> String {
  match self {
    Project(_) => "project"
    Conversation(_) => "conversation"
    ConversationGroup(_) => "conversation-group"
    Placeholder(_) => "placeholder"
  }
}

///|
pub fn Entry::conversations(self : Entry) -> Array[@conversation.Input] {
  match self {
    Project(project) => project.conversations
    Conversation(row) => [row]
    ConversationGroup(group) => group.conversations
    Placeholder(_) => []
  }
}

///|
#derive(Debug, Eq)
pub(all) enum Intent {
  PickProject(@interop.ChannelId)
  AddCloudProject(allow_github~ : Bool)
  UnifiedNewConversation
  NewIndependentConversation
  NewWorkConversation
  NewCloudConversation
  ImportCloudConversation
  ImportGithubRepository
  RefreshCloudConversations
}

///|
#derive(Debug, Eq)
pub(all) struct Action {
  title : String
  disabled : Bool
  intent : Intent
}

///|
#derive(Debug, Eq)
pub(all) enum SecondaryAction {
  GithubRepository(disabled~ : Bool)
  ImportConversation(disabled~ : Bool)
}

///|
fn Action::tool_button(
  self : Action,
  id : String,
  icon : @html.Html,
  actions : Actions,
) -> @html.Html {
  @html.button(
    id~,
    class="sidebar-button sidebar-tool-button",
    type_="button",
    title=self.title,
    disabled=self.disabled,
    attrs=@html.Attrs::build().aria_label(self.title),
    on_click=(actions.run)(self.intent),
    [
      @html.span(class="sidebar-icon", icon),
      @html.span(class="sidebar-label", self.title),
    ],
  )
}

///|
fn SecondaryAction::button(
  self : SecondaryAction,
  key : String,
  actions : Actions,
  locale : @i18n.Locale,
) -> @html.Html {
  match self {
    GithubRepository(disabled~) => {
      let action : Action = {
        title: @messages.text(locale, ImportGithub),
        disabled,
        intent: ImportGithubRepository,
      }
      action.tool_button(
        key + ":github-import",
        @icons.icon(@icons.icon_github),
        actions,
      )
    }
    ImportConversation(disabled~) => {
      let action : Action = {
        title: @messages.text(locale, Import),
        disabled,
        intent: ImportCloudConversation,
      }
      action.tool_button(
        key + ":import",
        @icons.icon(@icons.icon_chat_import),
        actions,
      )
    }
  }
}

///|
#derive(Debug, Eq)
pub(all) struct Input {
  id : String
  header : (String, Action?)?
  // In project focus, the recent list owns the unscoped keyboard search IDs.
  project_row_scope : String?
  action : Action?
  secondary_actions : Array[SecondaryAction]
  entries : Array[Entry]
}

///|
pub(all) struct Actions {
  run : (Intent) -> @cmd.Cmd
  project : @project.Actions
  conversation : @conversation.Actions
}

///|
fn Actions::placeholder_component(
  self : Actions,
  input : @rabbita.Val[Placeholder],
  search : @rabbita.Val[@conversation.Search],
) -> @rabbita.Val[(String, @html.Html)] {
  input.map2(search, (row, search) => {
    if !search.query.is_blank() {
      return ("placeholder:\{row.id}", @html.nothing)
    }
    let mut class = "conversation-row placeholder"
    if row.nested {
      class += " nested"
    }
    if !row.class_name.is_empty() {
      class = class + " " + row.class_name
    }
    let children : Array[@html.Html] = []
    children.push(
      @html.span(
        class=if row.action is Some(_) {
          "sidebar-label sidebar-notice"
        } else {
          "sidebar-label"
        },
        row.label,
      ),
    )
    if row.action is Some(action) {
      children.push(
        @html.button(
          class="console-account-action",
          disabled=action.disabled,
          on_click=(self.run)(action.intent),
          action.title,
        ),
      )
    }
    ("placeholder:\{row.id}", @html.div(class~, children))
  })
}

///|
fn Actions::conversation_group_component(
  self : Actions,
  input : @rabbita.Val[ConversationGroup],
  locale : @rabbita.Val[@i18n.Locale],
  search : @rabbita.Val[@conversation.Search],
  menu~ : @menu.Menu[String],
) -> @rabbita.Val[(String, @html.Html)] {
  let rows = input
    .map3(locale, search, (group, locale, search) => {
      @vector.from_array(group.conversations.map(row => (locale, row, search)))
    })
    .assoc_by(
      (_, row) => {
        @conversation.component(
          row.map(parts => parts.0),
          row.map(parts => parts.1),
          self.conversation,
          row.map(parts => parts.2),
          menu~,
        )
      },
      by=row => row.1.id(),
    )
  let (folded, toggle) = @rabbita.create_state_with_init(
    init=_ => (false, @cmd.none),
    update=(folded, _ : Unit, _) => (!folded, @cmd.none),
  )
  input.map4(rows, search, folded, (group, rows, search, folded) => {
    let key = group.key()
    let collapsed = folded && search.query.is_blank()
    let label = @project.disclosure_label(
      key,
      group.label,
      group.label,
      collapsed~,
      toggle(()),
    )
    let trailing = match group.action {
      Some(action) =>
        [
          @html.div(
            class="workspace-actions",
            @project.new_conversation_button(
              action.title,
              (self.run)(action.intent),
              disabled=action.disabled,
            ),
          ),
        ]
      None => []
    }
    (
      key,
      @project.disclosure_branch(
        key,
        group.label,
        label,
        trailing,
        Map::from_iter(rows.iter()),
        collapsed~,
      ),
    )
  })
}

///|
fn Actions::entry_component(
  self : Actions,
  focus : @project.Focus?,
  input : @rabbita.Val[Entry],
  locale : @rabbita.Val[@i18n.Locale],
  search : @rabbita.Val[@conversation.Search],
  menu~ : @menu.Menu[String],
) -> @rabbita.Val[(String, @html.Html)] {
  input.switch_by(
    entry => {
      match entry {
        Project(initial) => {
          let project_input = input.map(entry => {
            match entry {
              Project(project) => project
              _ => initial
            }
          })
          @project.component(
            project_input,
            self.project,
            locale,
            search,
            focus?,
            menu~,
          )
        }
        Conversation(initial) => {
          let conversation_input = input.map(entry => {
            match entry {
              Conversation(conversation) => conversation
              _ => initial
            }
          })
          @conversation.component(
            locale,
            conversation_input,
            self.conversation,
            search,
            menu~,
          )
        }
        ConversationGroup(initial) => {
          let group = input.map(entry => {
            match entry {
              ConversationGroup(value) => value
              _ => initial
            }
          })
          self.conversation_group_component(group, locale, search, menu~)
        }
        Placeholder(initial) => {
          let placeholder_input = input.map(entry => {
            match entry {
              Placeholder(placeholder) => placeholder
              _ => initial
            }
          })
          self.placeholder_component(placeholder_input, search)
        }
      }
    },
    by=entry => entry.kind(),
  )
}

///|
#derive(Eq)
pub(all) struct RenderedSection {
  tools : @html.Html
  row : (String, @html.Html)
}

///|
/// Keyed entries retain their component state across insertion and reorder.
pub fn component(
  input : @rabbita.Val[Input],
  actions : Actions,
  locale : @rabbita.Val[@i18n.Locale],
  search : @rabbita.Val[@conversation.Search],
  menu~ : @menu.Menu[String],
) -> @rabbita.Val[RenderedSection] {
  let drag = ProjectDragController::new()
  let drag_sub_id = fresh_project_drag_id()
  let _ = @rabbita.create_state((), update=(m, _ : Unit, _) => (m, @cmd.none), subscriptions=(
    _,
    _,
  ) => {
    @sub.custom_sub(
      drag_sub_id,
      @sub.Scope::Local,
      ProjectDragSub,
      @sub.SubLoader((_, _) => {
        Some({
          unload: _ => drag.cancel(suppress_click=false),
          update_tagger: _ => (),
        })
      }),
    )
  })
  let entry_inputs = input.map3(locale, search, (input, locale, search) => {
    @vector.from_array(input.entries.map(entry => (locale, entry, search)))
  })
  let entry_rows = input
    .map(input => input.project_row_scope)
    .switch_by(
      scope => {
        let focus = scope.map(scope => {
          let (folded, update) = @rabbita.create_variable(false)
          @project.Focus::{ scope, folded, toggle: update(folded => !folded), }
        })
        entry_inputs.assoc_by(
          (_, entry) => {
            actions.entry_component(
              focus,
              entry.map(pair => pair.1),
              entry.map(pair => pair.0),
              entry.map(parts => parts.2),
              menu~,
            )
          },
          by=entry => entry.1.key(),
        )
      },
      by=scope => {
        match scope {
          Some(scope) => "focus:\{scope}"
          None => "overview"
        }
      },
    )
  let (folded, set_folded) = @rabbita.create_variable(false)
  input.map6(entry_rows, locale, folded, search, menu.target(), (
    input,
    entry_rows,
    locale,
    folded,
    search,
    target,
  ) => {
    // The shipped iPhone shell uses the legacy class and `section:<id>:` prefix.
    let key = "section:\{input.id}:group"
    let content_id = key + ":content"
    let tools : Array[@html.Html] = []
    if input.action is Some(action) {
      tools.push(
        action.tool_button(
          key + ":primary",
          @icons.icon(@icons.icon_add),
          actions,
        ),
      )
    }
    for action in input.secondary_actions {
      tools.push(action.button(key, actions, locale))
    }
    let searching = !search.query.is_blank()
    let collapsed = folded && !searching && input.header is Some(_)
    let content = @html.div(
      id=content_id,
      class="sidebar-group-content sidebar-section-entries sidebar-disclosure-content",
      attrs=@html.Attrs::build()
        .aria_hidden(collapsed.to_string())
        .inert(collapsed)
        .on_mousedown(event => {
          drag.handle_mousedown(
            event,
            container_id=content_id,
            on_reorder=actions.project.reorder,
          )
        }),
      Map::from_iter(entry_rows.iter()),
    )
    let row = match input.header {
      None => content
      Some(_) if searching && input.entries.is_empty() => @html.nothing
      Some((title, action)) => {
        let header = [
          @rui.button(
            variant=Ghost,
            class="sidebar-section-toggle",
            style=[
              "justify-content:flex-start", "padding-inline:var(--space-4)", "height:2rem",
              "font-size:var(--font-size-md)", "font-weight:var(--font-weight-emphasis)",
              "background:transparent", "color:inherit",
            ],
            attrs=@html.Attrs::build()
              .aria_expanded((!collapsed).to_string())
              .aria_controls(content_id),
            on_click=set_folded(value => !value),
            disabled=searching,
            [
              @html.span(class="sidebar-label", title),
              @html.span(
                class="workspace-chevron",
                @icons.icon(@icons.icon_chevron_down),
              ),
            ],
          ),
        ]
        if action is Some(action) && !searching {
          let element_id = input.id + "-add"
          let attrs = @html.Attrs::build().aria_label(action.title)
          let (attrs, command) = if action.intent
            is AddCloudProject(allow_github=true) {
            (
              menu.trigger_attrs(
                target=element_id,
                element_id~,
                open=target == Some(element_id),
                align=End,
                attrs~,
              ),
              menu.toggle(target=element_id, element_id~, align=End),
            )
          } else {
            (attrs, (actions.run)(action.intent))
          }
          header.push(
            @rui.button(
              variant=Ghost,
              size=IconSm,
              class="sidebar-section-add",
              id=element_id,
              title=action.title,
              attrs~,
              disabled=action.disabled,
              on_click=@cmd.batch([set_folded(_ => false), command]),
              @icons.icon(
                match action.intent {
                  PickProject(_)
                  | AddCloudProject(..)
                  | ImportGithubRepository => @icons.icon_new_folder
                  _ => @icons.icon_add
                },
              ),
            ),
          )
        }
        @html.div(
          class=if collapsed {
            "sidebar-section sidebar-disclosure is-collapsed"
          } else {
            "sidebar-section sidebar-disclosure"
          },
          [@html.div(class="sidebar-section-heading", header), content],
        )
      }
    }
    { tools: @html.fragment(tools), row: (key, row), }
  })
}
