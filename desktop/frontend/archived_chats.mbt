// Settings' archived-conversations page. Archived records live in each
// store's `archived` twin and arrive with the host's archived reply, not the
// live list; Codex keeps its own archived tasks and Cloud its archived chats.
// The page groups all of them the way the sidebar groups live conversations.

///|
#derive(Eq)
priv struct DeviceArchive {
  channel : @interop.ChannelId
  chat_root : Result[@common.Uri, String]?
  archived : Array[@transcript.SessionListItem]
}

///|
fn DeviceState::archive(self : DeviceState) -> DeviceArchive {
  { channel: self.channel, chat_root: self.chat_root, archived: self.archived, }
}

///|
fn cloud_archive_value(
  state : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
) -> @rabbita.Val[Array[@conversation.Input]] {
  let cloud = state.map(m => m.cloud)
  let catalog = cloud.map(c => c.sidebar_sessions())
  let sessions = catalog.map2(cloud.map(c => c.user_id), (catalog, account) => {
    @vector.from_array(
      if account is Some(account) {
        catalog.filter_map(s => {
          if s.archived {
            Some((account, s))
          } else {
            None
          }
        })
      } else {
        []
      },
    )
  })
  let confirmed = cloud.map(c => !c.sessions.is_empty())
  let active = state.map(m => {
    if m.screen is Chat {
      m.cloud_identity()
    } else {
      None
    }
  })
  let histories = cloud.map(c => c.conversations)
  let deletions = cloud.map(c => c.deletions)
  let saves = cloud.map(c => c.metadata_saves)
  let rename = state.map(m => m.conversation_rename)
  sessions
  .assoc_by(
    (key, session) => {
      let (account, id) = key
      let conversation = histories.map(histories => histories.get(id))
      session.map8(
        locale,
        confirmed,
        active.map(owner => owner == Some(@interop.Cloud(account~, session=id))),
        conversation,
        deletions
        .map(d => d.contains(id))
        .map2(saves.map(s => s.contains(id)), (d, s) => d || s),
        rename,
        state.map(m => m.changes),
        (item, locale, confirmed, active, history, pending, rename, changes) => {
          cloud_chat_row(
            item.1,
            account,
            locale,
            confirmed,
            active,
            history,
            pending,
            rename,
            pull_request=pull_request_badge(
              changes,
              locale,
              item.1.pull_requests,
              owner=@interop.Cloud(account~, session=id),
            ),
          )
        },
      )
    },
    by=pair => (pair.0, pair.1.id),
  )
  .map(rows => ordered_by_recency(rows.to_array()))
}

///|
fn archive_groups_value(
  state : @rabbita.Val[Model],
  locale : @rabbita.Val[@i18n.Locale],
) -> @rabbita.Val[Array[@archived_chats.Group]] {
  let devices = state
    .map(m => m.devices)
    .map(devices => devices.map(DeviceState::archive))
  devices.map7(
    state.map(m => m.focused),
    state.map(m => m.is_desktop),
    state.map(m => m.console.roster),
    state.map(m => m.codex).map(c => c.archived_catalog()),
    cloud_archive_value(state, locale),
    locale,
    archived_groups,
  )
}

///|
/// Every archived conversation this window can reach: Cloud chats first, then
/// one group per project, then rows whose project could not be resolved. A parent
/// and its archived sub-run records are one conversation, so only roots get a
/// row; restoring or deleting one moves the complete family together. An old
/// orphan child still owns a row and can therefore be restored. The desktop
/// window lists every device, as its sidebar does; a browser page lists its
/// own.
fn archived_groups(
  devices : Array[DeviceArchive],
  focused : @interop.ChannelId,
  desktop : Bool,
  roster : Array[DeviceMeta],
  codex : @codex.Archive,
  chats : Array[@conversation.Input],
  locale : @i18n.Locale,
) -> Array[@archived_chats.Group] {
  let other : Array[@conversation.Input] = []
  let projects : Array[(String, String, Array[@conversation.Input])] = []
  let place = (dev : DeviceArchive, row : @conversation.Input) => {
    let workspace = row.id
      .root()
      .bind(path => @resource.of_path(dev.channel, path))
    guard workspace is Some(workspace) else {
      other.push(row)
      return
    }
    // Retired standalone chats stay on disk but out of every catalog.
    if is_chat_workspace(dev.channel, dev.chat_root, workspace) {
      return
    }
    let key = dev.channel.uri_authority() + "\n" + workspace.path
    match projects.search_by(entry => entry.0 == key) {
      Some(index) => projects[index].2.push(row)
      None => {
        let label = @resource.label(workspace)
        // The desktop window lists several devices together; a browser page
        // shows only its own.
        let label = if !desktop || dev.channel == Local {
          label
        } else {
          roster
          .iter()
          .find_first(host => host.id == dev.channel.device_id())
          .map_or(label, host => host.name + " · " + label)
        }
        projects.push((key, label, [row]))
      }
    }
  }
  for dev in devices {
    guard desktop || dev.channel == focused else { continue }
    let channel = dev.channel.uri_authority()
    for tree in @transcript.session_tree(dev.archived) {
      let item = tree.item
      place(dev, {
        id: @conversation.Id(
          source=@conversation.OpenSeekArchived,
          channel~,
          conversation=item.id,
          root=item.workspace.path,
        ),
        title: item.id,
        label: session_item_label(item),
        nested: false,
        active: false,
        loading: false,
        load_failed: false,
        running: false,
        openable: true,
        rename: None,
        run_mark: @conversation.NoRunMark,
        pull_request: None,
        trailing: [
          @conversation.Restore(title=shell_text(locale, RestoreHint)),
          @conversation.Delete(title=shell_text(locale, DeleteArchivedHint)),
        ],
      })
    }
    // Codex state mirrors the focused device only.
    if dev.channel == focused {
      for row in codex.rows(locale~, focused) {
        place(dev, row)
      }
    }
  }
  let groups : Array[@archived_chats.Group] = []
  if !chats.is_empty() {
    groups.push({ kind: Chats, rows: chats, })
  }
  for project in projects {
    groups.push({ kind: Project(project.1), rows: project.2, })
  }
  if !other.is_empty() {
    groups.push({ kind: Other, rows: other, })
  }
  groups
}

///|
/// Archived rows route through the same dispatcher as sidebar conversations.
fn archived_chats_actions(dispatch : @cmd.Emit[Msg]) -> @archived_chats.Actions {
  let sidebar = SidebarDispatcher::{ emit: dispatch, }
  {
    open: id => sidebar.conversation_open(id),
    restore: id => sidebar.conversation_restore(id),
    delete: id => sidebar.conversation_delete(id),
  }
}
