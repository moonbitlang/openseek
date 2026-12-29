///|
fn State::native_installed_actions(
  self : State,
  input : Input,
  form : @mobile_shell.Form[Msg],
  item : Installation,
) -> Unit {
  let locale = input.locale
  if item.builtin {
    form.items.push({ "kind": "badge", "title": ui(locale, Builtin) })
    return
  }
  let pending = item
    .identity()
    .bind(id => self.pending_action(input.library, id))
  let locked = self.pending_enabled(input.library, item.id) ||
    pending.map_or(false, action => action.blocks_enablement())
  form.toggle(
    "toggle:" + item.id,
    ui(locale, if item.enabled { Enabled } else { Disabled }),
    item.enabled,
    ToggleEnabled(item.id),
    enabled=!locked,
  )
  if pending is Some(action) {
    form.text(ui(locale, action.label()))
  } else if item.identity() is Some(_) {
    if self.update_candidate(input.library, item) is Some(update) {
      form.button(
        "update:" + item.id,
        ui(locale, UpdateTo(update.registry.version)),
        Update(update),
      )
    }
    form.button(
      "remove:" + item.id,
      ui(locale, Uninstall),
      Uninstall(item),
      danger=true,
    )
  }
}

///|
fn State::native_install(
  self : State,
  input : Input,
  form : @mobile_shell.Form[Msg],
  item : Skill[RegistryRef],
  installed~ : Bool,
) -> Unit {
  let pending = self.pending_action(input.library, item.registry.module_name)
  let label = match pending {
    Some(action) => action.label()
    None => if installed { InstalledLabel } else { Install }
  }
  form.button(
    "install:" + item.registry.label(),
    ui(input.locale, label),
    Install(item),
    enabled=!installed && pending is None,
  )
}

///|
/// The existing toolbar owns tabs, refresh, close and back. Content is
/// independently optional for clients that still use the Web list.
pub fn State::native_content(
  self : State,
  input : Input,
) -> @mobile_shell.Form[Msg] {
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  let locale = input.locale
  fn text(key : UiMessage) -> String {
    ui(locale, key)
  }
  let target = self.detail_target(input.library)
  if input.available() {
    for message in notice_messages(self, input, target) {
      form.text(message, error=true)
    }
    if target is Some(target) {
      let skill = target.skill()
      form.section(skill.title())
      if target is Installed({ builtin: true, .. }) {
        form.items.push({ "kind": "badge", "title": text(Builtin) })
      }
      if !skill.description.is_empty() {
        form.text(skill.description)
      }
      match self.preview_for(input.library) {
        Ready(content~, ..) =>
          form.items.push({
            "kind": "document",
            "title": "SKILL.md",
            "detail": content.body,
            "copy": text(CopyDocument),
            "value": content.source,
          })
        Failed(message~, ..) => form.text(message, error=true)
        _ => form.text(text(LoadingDocument))
      }
      return form
    }
  }
  input.selector().picker(form, "library", library => SelectLibrary(library))
  if self.section is InstalledSkills {
    self.filter
    .selector(locale)
    .picker(form, "status", value => FilterBy(value))
  }
  form.field(
    "query",
    text(Search),
    self.query,
    query => QueryChanged(query),
    input="search",
  )
  if !self.query.is_empty() || !(self.filter is AllSkills) {
    form.button("clear", text(Clear), ClearFilters)
  }
  guard input.available() else {
    form.text(text(LibraryUnavailable))
    return form
  }
  if (self.section is Discover || self.filter is WithUpdates) &&
    !(self.catalog is Ready(library~, ..) && library == input.library) {
    match self.catalog {
      Failed(library~, message~) if library == input.library =>
        form.text(message, error=true)
      _ => form.text(text(LoadingCatalog))
    }
  } else if self.installed_loading {
    form.text(text(Loading))
  } else if self.section is Discover && self.catalog is Ready(items~, ..) {
    let installed = input.installed_registry_skills()
    let visible = items.filter(item => item.for_display().matches(self.query))
    if visible.is_empty() {
      form.text(text(if items.is_empty() { EmptyRegistry } else { NoMatch }))
    }
    for item in visible {
      let source = item.registry.label()
      form.section(source)
      form.button(
        "preview:" + source,
        source,
        PreviewMarket(item),
        detail=item.description,
      )
      self.native_install(
        input,
        form,
        item,
        installed=installed.contains(item.registry.module_name),
      )
    }
  } else {
    let visible = self.visible_installed(input, locale)
    if visible.is_empty() {
      form.text(
        text(if input.installed.is_empty() { EmptyInstalled } else { NoMatch }),
      )
    }
    for menu in visible {
      let item = menu.item
      let title = item.skill.title()
      form.section(title)
      form.button(
        "preview:" + item.id,
        title,
        PreviewInstalled(item),
        detail=item.skill.description,
      )
      self.native_installed_actions(input, form, item)
    }
  }
  form
}
