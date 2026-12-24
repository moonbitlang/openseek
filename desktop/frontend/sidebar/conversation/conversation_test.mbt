///|
fn live_row(
  source : @conversation.ConversationSource,
  trailing : Array[@conversation.TrailingAction],
  running~ : Bool = false,
  pinned~ : Bool = false,
) -> @conversation.Input {
  {
    id: @conversation.Id(source~, channel="local", conversation="chat-1"),
    title: "chat-1",
    label: "Chat one",
    nested: false,
    active: false,
    pinned,
    loading: false,
    load_failed: false,
    running,
    openable: true,
    rename: None,
    origin: None,
    worktree: None,
    run_mark: NoRunMark,
    pull_request: None,
    trailing,
  }
}

///|
/// The menu's actions as (label, enabled, destructive), separators dropped.
fn menu_actions(input : @conversation.Input) -> Array[(String, Bool, Bool)] {
  let actions : @conversation.Actions = {
    open: _ => @cmd.none,
    pin: (_, _) => @cmd.none,
    archive: _ => @cmd.none,
    restore: _ => @cmd.none,
    delete: _ => @cmd.none,
    rename: (_, _, _) => @cmd.none,
    rename_edit: (_, _) => @cmd.none,
  }
  let items : Array[(String, Bool, Bool)] = []
  for entry in input.menu_entries(actions).unwrap_or([]) {
    if entry is @action_menu.Action(item) {
      items.push((item.label, item.enabled, item.destructive))
    }
  }
  items
}

///|
test "a live row lists Delete only where its source offers one" {
  let deletable = live_row(OpenSeekLive, [
    Archive(title="Archive"),
    Delete(title="Delete permanently"),
  ])
  assert_eq(menu_actions(deletable), [
    ("Pin", true, false),
    ("Rename…", true, false),
    ("Archive", true, false),
    ("Delete…", true, true),
  ])
  assert_eq(menu_actions({ ..deletable, pinned: true, }), [
    ("Unpin", true, false),
    ("Rename…", true, false),
    ("Archive", true, false),
    ("Delete…", true, true),
  ])
  let archive_only = live_row(OpenSeekLive, [Archive(title="Archive")])
  assert_eq(menu_actions(archive_only), [
    ("Pin", true, false),
    ("Rename…", true, false),
    ("Archive", true, false),
  ])
  assert_eq(
    menu_actions({ ..deletable, running: true, }),
    menu_actions(deletable),
  )
  assert_eq(
    menu_actions({
      ..deletable,
      id: @conversation.Id(
        source=CloudLive,
        channel="account",
        conversation="cloud",
      ),
    }),
    menu_actions(deletable),
  )
  let archived = live_row(CloudArchived, [
    Restore(title="Restore"),
    Delete(title="Delete"),
  ])
  assert_eq(menu_actions(archived), [
    ("Restore", true, false),
    ("Delete…", true, true),
  ])
  assert_eq(
    menu_actions({ ..archived, running: true, }),
    menu_actions(archived),
  )
}
