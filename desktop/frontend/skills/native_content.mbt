///|
fn State::native_card(
  self : State,
  input : Input,
  form : @mobile_shell.Form[Msg],
  entry : SkillEntry,
) -> Unit {
  let locale = input.locale
  let (id, skill, preview) = match entry {
    Available(item) =>
      (item.registry.label(), item.for_display(), PreviewMarket(item))
    InstalledEntry(item, ..) => (item.id, item.skill, PreviewInstalled(item))
  }
  let title = skill.title()
  let menu : Array[Json] = []
  let fields : Map[String, Json] = {
    "kind": "skillCard",
    "title": Json(title),
    "preview": form.button_item(
      "preview:" + id,
      title,
      preview,
      detail=skill.description,
    ),
  }
  if entry.badge() is Some(badge) {
    fields["badge"] = { "kind": "badge", "title": ui(locale, badge) }
  }
  let pending = self.pending_action(input.library, entry.target())
  let progress = pending.bind(action => action.label())
  let enabled = pending is None
  if entry.primary() is Some((label, message)) {
    let prefix = if entry is Available(_) { "install:" } else { "update:" }
    fields["primary"] = form.button_item(
      prefix + id,
      ui(locale, progress.unwrap_or(label)),
      message,
      enabled~,
    )
  } else if progress is Some(label) {
    fields["progress"] = {
      "kind": "text",
      "title": ui(locale, label),
      "error": false,
    }
  }
  if entry is InstalledEntry(item, ..) && !(item.management is Fixed) {
    menu.push(
      form.button_item(
        "toggle:" + id,
        ui(locale, if item.enabled { Disable } else { Enable }),
        ToggleEnabled(id),
      ),
    )
    if item.management is Manageable {
      menu.push(
        form.button_item(
          "remove:" + id,
          ui(locale, Uninstall),
          Uninstall(item),
          danger=true,
          enabled~,
        ),
      )
    }
  }
  fields["menu"] = Json(menu)
  form.items.push(Json(fields))
}

///|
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
      if target is Installed({ management: Fixed, .. }) {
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
  if !self.query.is_empty() ||
    (self.section is InstalledSkills && !(self.filter is AllSkills)) {
    form.button("clear", text(Clear), ClearFilters)
  }
  let entries = self.visible_entries(input)
  for (message, error) in self.list_messages(input, entries) {
    form.text(message, error~)
  }
  for entry in entries {
    self.native_card(input, form, entry)
  }
  form
}
