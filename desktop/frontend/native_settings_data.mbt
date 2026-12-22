///|
#derive(Eq)
priv struct NativeData {
  preferences : Array[(PrivacySetting, AccountPreferences)]
  busy : Bool
  query : String
  groups : Array[@archived_chats.Group]
  delete : DeleteDialogState
  prompt : (String, Bool)?
}

///|
fn Model::web_delete_open(self : Model) -> Bool {
  self.delete_confirm is Open(_) &&
  !(@mobile_shell.owns(SettingsData) &&
  self.settings_navigation_page() == Some("data"))
}

///|
fn Model::native_data(self : Model) -> NativeData {
  {
    preferences: if self.account is Some(_) {
      [
        (Improvement, self.account_controls.preferences),
        (BackgroundAccess, self.account_controls.background_access),
      ]
    } else {
      []
    },
    busy: self.console.busy || self.account_controls.connecting,
    query: self.archived_chats_query,
    groups: archived_groups(
      self.devices.filter_map(Device::archive),
      self.focused,
      self.is_desktop,
      ordered_by_recency(self.cloud_chat_rows(archived=true)),
      self.locale,
    ),
    delete: self.delete_confirm,
    prompt: if self.delete_confirm is Open(_) {
      Some(delete_prompt(self.locale, self.delete_confirm, self.cloud))
    } else {
      None
    },
  }
}

///|
fn NativeData::form(
  self : NativeData,
  locale : @i18n.Locale,
) -> @mobile_shell.Form[Msg] {
  let form : @mobile_shell.Form[Msg] = @mobile_shell.Form::new()
  fn text(key : @archived_chats.Message) -> String {
    @archived_chats.text(locale, key)
  }
  if !self.preferences.is_empty() {
    form.section(@settings.text(locale, Privacy))
  }
  for pair in self.preferences {
    let (setting, prefs) = pair
    guard setting.labels(prefs) is Some((label, description)) else { continue }
    let title = @settings.text(locale, label)
    let detail = @settings.text(locale, description)
    let id = match setting {
      Improvement => "sharing"
      BackgroundAccess => "backgroundAccess"
    }
    let interactive = !prefs.pending && !self.busy && self.prompt is None
    if prefs.value is Some(enabled) {
      form.toggle(
        id,
        title,
        enabled,
        AccountPreferencesChanged(setting, !enabled),
        enabled=interactive,
        detail~,
      )
      if prefs.error is Some(error) {
        form.text(
          @settings.text(locale, PreferencesSaveFailed(error.text(locale))),
          error=true,
        )
      }
    } else if prefs.error is Some(error) {
      form.button(
        "retry:" + id,
        title,
        RetryAccountPreferences(setting),
        enabled=interactive,
        detail=error.text(locale),
      )
    } else if prefs.pending {
      form.items.push({
        "kind": "text",
        "title": title,
        "detail": @settings.text(locale, LoadingSettings),
        "pending": true,
      })
    } else {
      form.text(title, detail~)
    }
  }
  let summary = [
    text(Title),
    text(ArchivedCount(@archived_chats.count(self.groups))),
    text(Description),
  ]
  let filter : Json = if self.groups.is_empty() {
    Json::null()
  } else {
    if self.prompt is None {
      form.register_edit("filter", query => ArchivedChatsQueryChanged(query))
    }
    { "id": "filter", "label": text(Filter), "value": self.query }
  }
  let shown = @archived_chats.filtered(locale, self.groups, self.query)
  let groups : Array[Json] = []
  for index, group in shown {
    let rows : Array[Json] = []
    for row in group.rows {
      let key = row.id.key()
      let open = if row.openable {
        form.control(
          "open:" + key,
          row.label,
          conversation_open_message(row.id),
          enabled=self.prompt is None,
        )
      } else {
        Json::null()
      }
      let actions : Array[Json] = []
      let enabled = @archived_chats.actions_enabled(row) && self.prompt is None
      for action in row.trailing {
        match action {
          Restore(..) =>
            actions.push(
              form.control(
                "restore:" + key,
                text(Restore),
                conversation_restore_message(row.id),
                enabled~,
              ),
            )
          Delete(..) =>
            actions.push(
              form.control(
                "delete:" + key,
                text(Delete),
                conversation_delete_message(row.id),
                enabled~,
                danger=true,
              ),
            )
          Archive(..) => ()
        }
      }
      let badge = if row.id.source() is CloudArchived {
        Json::string(text(CloudBadge))
      } else {
        Json::null()
      }
      rows.push({
        "id": key,
        "title": row.label,
        "badge": badge,
        "open": open,
        "actions": actions,
      })
    }
    groups.push({
      "id": index.to_string(),
      "title": @archived_chats.group_label(locale, group.kind),
      "rows": rows,
    })
  }
  let confirmation : Json = match self.prompt {
    Some((message, enabled)) =>
      {
        "title": shell_text(locale, DeleteChatQuestion),
        "message": message,
        "cancel": form.control(
          "cancel",
          shell_text(locale, CancelLabel),
          CancelDeleteSession,
        ),
        "confirm": form.control(
          "confirm",
          shell_text(locale, DeletePermanently),
          ConfirmDeleteSession,
          enabled~,
          danger=true,
        ),
      }
    None => Json::null()
  }
  let empty = if shown.is_empty() {
    Json::string(text(if self.groups.is_empty() { Empty } else { NoMatches }))
  } else {
    Json::null()
  }
  form.items.push({
    "kind": "archive",
    "title": text(Title),
    "archive": {
      "summary": summary,
      "empty": empty,
      "filter": filter,
      "groups": groups,
      "confirmation": confirmation,
    },
  })
  form
}
