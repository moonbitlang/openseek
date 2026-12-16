///|
#derive(Eq)
priv struct NativeSettingsAppearance {
  account_epoch : Int32
  locale : @i18n.Locale
  display : DisplayPreferences
  show_sidebar_layout : Bool
}

///|
fn Model::native_settings_appearance(self : Model) -> NativeSettingsAppearance? {
  guard self.settings_section is Appearance &&
    !self.settings_overview &&
    self.settings_navigation_page() is Some(_) &&
    self.native_toolbar_uncovered() else {
    return None
  }
  Some({
    account_epoch: self.account_epoch,
    locale: self.locale,
    display: self.display,
    show_sidebar_layout: !self.native_sidebar,
  })
}

///|
fn NativeSettingsAppearance::groups(
  self : NativeSettingsAppearance,
) -> Array[AppearanceGroup] {
  appearance_groups(
    self.locale,
    self.display,
    show_sidebar_layout=self.show_sidebar_layout,
  )
}

///|
impl ToJson for AppearanceGroup with fn to_json(group) {
  { "title": group.title, "rows": group.rows }
}

///|
fn AppearanceRow::control_id(self : AppearanceRow, value : String) -> String {
  self.id + ":" + value
}

///|
impl ToJson for AppearanceRow with fn to_json(row) {
  let options : Array[Json] = row.options.map(option => {
    "id": row.control_id(option.value),
    "label": option.label,
    "selected": row.selected == option.value,
  })
  { "id": row.id, "label": row.label, "detail": row.detail, "options": options }
}

///|
fn NativeSettingsAppearance::action(
  self : NativeSettingsAppearance,
  id : String,
) -> Msg? {
  for group in self.groups() {
    for row in group.rows {
      for option in row.options {
        if row.control_id(option.value) == id {
          return Some((row.change)(option.value))
        }
      }
    }
  }
  None
}
