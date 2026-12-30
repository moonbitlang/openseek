///|
pub using @skill_store {
  type Skill,
  type RegistryRef,
  type Installation,
  type Change,
  type SkillReplyError,
  installation,
  market_skill,
}

///|
fn State::display_enabled(
  self : State,
  library : Library,
  item : Installation,
) -> Bool {
  for op in self.busy {
    if op.library == library &&
      op.action is SettingEnabled(id~, enabled~, ..) &&
      id == item.id {
      return enabled
    }
  }
  item.enabled
}

///|
/// Project pending toggles over committed data. Dropping a failed operation
/// reveals the latest authoritative value, not a potentially stale backup.
pub fn State::effective_installed(
  self : State,
  library : Library,
  items : Array[Installation],
) -> Array[Installation] {
  self.busy.fold(init=items, (current, op) => {
    guard op.library == library &&
      op.action is SettingEnabled(id~, enabled~, ..) else {
      return current
    }
    Change::EnabledChanged(id~, enabled~).apply(current)
  })
}

///|
fn matches_action(change : Change, action : PendingSkillAction) -> Bool {
  match (change, action) {
    (Upsert(item), Installing(source~) | Updating(source~)) =>
      item.skill.title() == source
    (Removed(id), Uninstalling(id=target, ..)) => id == target
    (EnabledChanged(id~, enabled~), SettingEnabled(id=target, enabled=value, ..)
    ) => id == target && enabled == value
    _ => false
  }
}

///|
/// A host broadcasts at commit time, before the RPC can return. Don't replay
/// that reply over a later change made by a second client.
pub fn State::observe(
  self : State,
  library : Library,
  change : Change,
) -> State {
  guard !self.busy.is_empty() else { return self }
  let busy = self.busy.filter(op => {
    op.library != library || !matches_action(change, op.action)
  })
  { ..self, busy, }
}
