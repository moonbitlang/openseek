///|
#derive(Eq)
priv enum SkillEntry {
  Available(Skill[RegistryRef])
  InstalledEntry(Installation, update~ : Skill[RegistryRef]?)
}

///|
fn SkillEntry::badge(self : SkillEntry) -> UiMessage? {
  match self {
    InstalledEntry({ management: Fixed, .. }, ..) => Some(Builtin)
    InstalledEntry({ enabled: false, .. }, ..) => Some(Disabled)
    _ => None
  }
}

///|
fn SkillEntry::target(self : SkillEntry) -> PendingTarget {
  match self {
    Available(item) => Registry(item.registry.module_name)
    InstalledEntry(item, ..) => item.target()
  }
}

///|
fn SkillEntry::primary(self : SkillEntry) -> (UiMessage, Msg)? {
  match self {
    Available(item) => Some((Install, Install(item)))
    InstalledEntry(_, update=Some(item)) =>
      Some((UpdateTo(item.registry.version), Update(item)))
    InstalledEntry(_, update=None) => None
  }
}

///|
fn State::visible_entries(self : State, input : Input) -> Array[SkillEntry] {
  // Without a successful library read we cannot offer Install safely: an
  // unknown entry might already be installed or built in.
  guard self.installed_count(input) is Some(_) else { return [] }
  let entries : Array[SkillEntry] = []
  let items = self.effective_installed(input.library, input.installed)
  for item in items {
    guard item.skill.matches(self.query) else { continue }
    let visible = match self.filter {
      AllSkills => true
      EnabledSkills => item.enabled
      DisabledSkills => !item.enabled
      WithUpdates => item.can_update
    }
    if self.section is Discover || visible {
      entries.push(
        InstalledEntry(
          item,
          update=if item.can_update { item.market } else { None },
        ),
      )
    }
  }
  if self.section is Discover {
    for item in input.available_skills {
      if item.for_display().matches(self.query) {
        entries.push(Available(item))
      }
    }
  }
  entries
}

///|
fn State::list_messages(
  self : State,
  input : Input,
  entries : Array[SkillEntry],
) -> Array[(String, Bool)] {
  let locale = input.locale
  guard input.available() else {
    return [(ui(locale, LibraryUnavailable), false)]
  }
  if self.installed_loading {
    return [(ui(locale, Loading), false)]
  }
  if (self.section is Discover || self.filter is WithUpdates) &&
    input.catalog_error is Some(message) {
    return [(message, true)]
  }
  guard entries.is_empty() && self.installed_count(input) is Some(count) else {
    return []
  }
  let message = if count > 0 {
    NoMatch
  } else if self.section is InstalledSkills {
    EmptyInstalled
  } else if input.available_skills.is_empty() {
    EmptyRegistry
  } else {
    NoMatch
  }
  [(ui(locale, message), false)]
}
