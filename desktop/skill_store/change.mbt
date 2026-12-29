///|
#derive(Eq)
pub(all) enum Change {
  Upsert(Installation)
  Removed(String)
  EnabledChanged(id~ : String, enabled~ : Bool)
}

///|
pub fn Change::from_notification(
  change : @protocol.SkillChange,
) -> Change raise SkillReplyError {
  match change {
    Upsert(entry) => Upsert(installation(entry))
    Removed(id) => Removed(id)
    EnabledChanged(id~, enabled~) => EnabledChanged(id~, enabled~)
  }
}

///|
/// Applying the same commit twice (reply and broadcast) is a no-op. Only
/// insertion or a changed name can alter the library's name ordering.
pub fn Change::apply(
  self : Change,
  items : Array[Installation],
) -> Array[Installation] {
  let id = match self {
    Upsert(item) => item.id
    Removed(id) | EnabledChanged(id~, ..) => id
  }
  let index = items.search_by(item => item.id == id)
  match (self, index) {
    (Upsert(item), _) => {
      if index is Some(i) && items[i] == item {
        return items
      }
      let next = items.copy()
      if index is Some(i) {
        if items[i].skill.name == item.skill.name {
          next[i] = item
          return next
        }
        ignore(next.remove(i))
      }
      let pos = next
        .search_by(other => other.skill.name > item.skill.name)
        .unwrap_or(next.length())
      next.insert(pos, item)
      next
    }
    (Removed(_), Some(i)) => {
      let next = items.copy()
      ignore(next.remove(i))
      next
    }
    (EnabledChanged(enabled~, ..), Some(i)) => {
      let item = items[i]
      guard !(item.management is Fixed) && item.enabled != enabled else {
        return items
      }
      let next = items.copy()
      next[i] = { ..item, enabled, }
      next
    }
    (_, None) => items
  }
}

///|
/// During a read, the commit owns installation facts but the new snapshot
/// owns the catalog, including releases removed since the commit.
pub fn Change::merge(
  self : Change,
  items : Array[Installation],
  available : Array[Skill[RegistryRef]],
  replay~ : Bool,
) -> (Array[Installation], Array[Skill[RegistryRef]]) {
  match self {
    EnabledChanged(..) => (self.apply(items), available)
    Removed(id) => {
      let next = self.apply(items)
      guard items.iter().find_first(item => item.id == id)
        is Some({ market: Some(market), .. }) else {
        return (next, available)
      }
      let restored = available.copy()
      restored.push(market)
      (next, restored)
    }
    Upsert(item) => {
      guard item.skill.registry is Some(registry) else {
        return (self.apply(items), available)
      }
      let index = available.search_by(candidate => {
        candidate.registry.module_name == registry.module_name
      })
      let change = if replay {
        let market = match index {
          Some(i) => Some(available[i])
          None =>
            items
            .iter()
            .find_first(current => current.id == item.id)
            .bind(current => current.market)
        }
        Change::Upsert({
          ..item,
          market,
          can_update: item.management is Manageable &&
          market is Some(target) &&
          newer_target(registry.version, target.registry.version),
        })
      } else {
        self
      }
      let next = change.apply(items)
      guard index is Some(i) else { return (next, available) }
      let remaining = available.copy()
      ignore(remaining.remove(i))
      (next, remaining)
    }
  }
}
