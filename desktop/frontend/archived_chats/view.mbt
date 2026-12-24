// The Settings page that lists archived conversations, grouped like the
// sidebar: chats first, then one group per project. Rows are the same
// conversation inputs the sidebar draws, so their identities route through
// the root's sidebar dispatcher; this package only lays them out.

///|
/// Which list a group of archived rows belongs to.
#derive(Eq, Debug)
pub(all) enum GroupKind {
  Chats
  // The project's name, prefixed with its host's when the desktop window
  // lists a remote project beside local ones.
  Project(String)
  // Rows whose project could not be resolved.
  Other
}

///|
#derive(Eq, Debug)
pub(all) struct Group {
  kind : GroupKind
  rows : Array[@conversation.Input]
}

///|
pub(all) struct Actions {
  open : (@conversation.Id) -> @cmd.Cmd
  restore : (@conversation.Id) -> @cmd.Cmd
  delete : (@conversation.Id) -> @cmd.Cmd
}

///|
/// Every archived row the groups hold.
pub fn count(groups : Array[Group]) -> Int32 {
  groups.fold(init=0, (total, group) => total + group.rows.length())
}

///|
/// The groups narrowed to rows whose title or group name contains `query`
/// (case-insensitive). A blank query keeps everything; groups left without
/// rows disappear.
pub fn filtered(
  locale : @i18n.Locale,
  groups : Array[Group],
  query : String,
) -> Array[Group] {
  let query = query.trim().to_lower().to_owned()
  if query.is_empty() {
    return groups
  }
  groups.filter_map(group => {
    let rows = if group_label(locale, group.kind).to_lower().contains(query) {
      group.rows
    } else {
      group.rows.filter(row => row.matches(query))
    }
    if rows.is_empty() {
      None
    } else {
      Some({ ..group, rows, })
    }
  })
}

///|
pub fn group_label(locale : @i18n.Locale, kind : GroupKind) -> String {
  match kind {
    Chats => text(locale, Chats)
    Project(label) => label
    Other => text(locale, Other)
  }
}

///|
pub fn actions_enabled(row : @conversation.Input) -> Bool {
  !(row.id.source() is CloudArchived && row.running)
}

///|
fn row_view(
  locale : @i18n.Locale,
  row : @conversation.Input,
  actions : Actions,
) -> @html.Html {
  let badge = match row.id.source() {
    CloudArchived => Some(text(locale, CloudBadge))
    _ => None
  }
  let name : Array[@html.Html] = [
    @html.span(
      class="archived-chat-title",
      @conversation.heading(row.label, row.worktree),
    ),
  ]
  if badge is Some(badge) {
    name.push(@rui.badge(variant=Ghost, badge))
  }
  let title = if row.openable {
    @rui.button(
      variant=Ghost,
      class="archived-chat-open",
      style=["justify-content:flex-start"],
      title=row.title,
      on_click=(actions.open)(row.id),
      name,
    )
  } else {
    @html.span(class="archived-chat-open", title=row.title, name)
  }
  // A Cloud conversation that is still generating cannot be moved yet; the
  // sidebar row has always disabled its actions for the same reason.
  let enabled = actions_enabled(row)
  let buttons : Array[@html.Html] = []
  for action in row.trailing {
    match action {
      Restore(title~) =>
        buttons.push(
          @rui.button(
            variant=Outline,
            title~,
            disabled=!enabled,
            on_click=(actions.restore)(row.id),
            text(locale, Restore),
          ),
        )
      Delete(title~) =>
        buttons.push(
          @rui.button(
            variant=Destructive,
            title~,
            disabled=!enabled,
            on_click=(actions.delete)(row.id),
            text(locale, Delete),
          ),
        )
      Archive(..) => ()
    }
  }
  @html.div(class="archived-chat-row", [
    title,
    @html.div(class="archived-chat-actions", buttons),
  ])
}

///|
fn view(
  locale : @i18n.Locale,
  groups : Array[Group],
  query : String,
  on_query_change : @cmd.Emit[String],
  actions : Actions,
) -> @html.Html {
  let content : Array[@html.Html] = [
    @html.div(class="archived-chats-header", [
      @html.div(class="form-section-header", [
        @html.h2(text(locale, Title)),
        @html.span(
          class="archived-chats-count",
          text(locale, ArchivedCount(count(groups))),
        ),
      ]),
      @html.div(class="form-row-description", text(locale, Description)),
    ]),
  ]
  if groups.is_empty() {
    content.push(
      @html.div(class="archived-chats-empty-card", text(locale, Empty)),
    )
    return @ui.dialog_page(class="archived-chats-page", content)
  }
  content.push(
    @rui.input_group(attrs=@html.Attrs::build().data_set("focus-owner", ""), [
      @rui.input_group_addon(
        for_="archived-chats-filter",
        @icons.icon(@icons.icon_search),
      ),
      @rui.input_group_input(
        id="archived-chats-filter",
        input_type=@html.InputType::Search,
        value=query,
        placeholder=text(locale, Filter),
        on_input=on_query_change,
        attrs=@html.Attrs::build()
          .aria_label(text(locale, Filter))
          .data_set("focus-target", ""),
      ),
    ]),
  )
  let shown = filtered(locale, groups, query)
  if shown.is_empty() {
    content.push(
      @html.div(class="archived-chats-empty-card", text(locale, NoMatches)),
    )
  }
  for group in shown {
    content.push(
      @ui.form_section(
        group_label(locale, group.kind),
        Map::from_array(
          group.rows.map(row => (row.id.key(), row_view(locale, row, actions))),
        ),
      ),
    )
  }
  @ui.dialog_page(class="archived-chats-page", content)
}
