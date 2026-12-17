///|
fn State::native_installed_actions(
  self : State,
  input : Input,
  form : @mobile_shell.Form[Msg],
  item : InstalledItem,
) -> Unit {
  let locale = input.locale
  if item.builtin {
    form.text(ui(locale, Builtin))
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
        ui(locale, UpdateTo(update.version)),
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
  item : MarketItem,
  installed~ : Bool = false,
) -> Unit {
  if self.pending_action(input.library, item.identity()) is Some(action) {
    form.text(ui(input.locale, action.label()))
  } else if installed {
    form.text(ui(input.locale, InstalledLabel))
  } else {
    form.button(
      "install:" + source_label(item),
      ui(input.locale, Install),
      Install(item),
    )
  }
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
      form.section(preview_name(target))
      form.text(preview_meta(locale~, target))
      match detail_action_target(target, self, input) {
        Some(Installed(item)) =>
          self.native_installed_actions(input, form, item)
        Some(Market(item)) => self.native_install(input, form, item)
        None => form.text(text(NotInstalled))
      }
      match self.preview_for(input.library) {
        Ready(content~, ..) => {
          let doc = parse_skill_document(content)
          if !doc.metadata.is_empty() {
            form.section(text(Metadata))
            for item in doc.metadata {
              form.text(item.0, detail=item.1)
            }
          }
          form.items.push({
            "kind": "document",
            "title": "SKILL.md",
            "detail": doc.body,
            "copy": text(CopyDocument),
            "value": content,
          })
        }
        Failed(message~, ..) => form.text(message, error=true)
        _ => form.text(text(LoadingDocument))
      }
      return form
    }
  }
  let options = input.choices.filter(choice => {
    choice.available || choice.library == input.library
  })
  form.picker(
    "library",
    text(Library),
    input.library.key(),
    options.map(choice => (choice.library.key(), choice.label(locale))),
    key => {
      let choice = options
        .iter()
        .find_first(choice => choice.library.key() == key)
        .unwrap()
      SelectLibrary(choice.library)
    },
  )
  if self.section is InstalledSkills {
    form.picker(
      "status",
      text(Status),
      self.filter.wire(),
      status_choices.map(choice => (choice.1, text(choice.2))),
      value => {
        FilterBy(
          status_choices.iter().find_first(choice => choice.1 == value).unwrap().0,
        )
      },
    )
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
    let visible = items.filter(item => {
      matches(self.query, [
        item.name,
        item.description,
        item.author,
        source_label(item),
      ])
    })
    if visible.is_empty() {
      form.text(text(if items.is_empty() { EmptyRegistry } else { NoMatch }))
    }
    for item in visible {
      form.section(
        if item.author.is_blank() {
          item.module_name
        } else {
          item.author
        },
      )
      form.button(
        "preview:" + source_label(item),
        item.name,
        PreviewMarket(item),
        detail=item.description,
      )
      self.native_install(
        input,
        form,
        item,
        installed=installed.contains(item.identity()),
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
      form.section(preview_meta(locale~, Installed(item)))
      form.button(
        "preview:" + item.id,
        item.name,
        PreviewInstalled(item),
        detail=item.description,
      )
      self.native_installed_actions(input, form, item)
    }
  }
  form
}
