///|
#derive(Debug, Eq)
priv struct InstalledMenuInput {
  library : String
  locale : @i18n.Locale
  item : Installation
  locked : Bool
}

///|
fn installed_menu_input(
  locale : @i18n.Locale,
  state : State,
  input : Input,
  item : Installation,
) -> InstalledMenuInput {
  let pending = state.pending_action(input.library, item.target())
  { library: input.library.key(), locale, item, locked: pending is Some(_), }
}

///|
fn installed_menu(
  id : String,
  input : @rabbita.Val[InstalledMenuInput],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  input.switch_by(
    input => {
      let { item, locale, locked, .. } = input
      let label = ui(locale, if item.enabled { Disable } else { Enable })
      let entries : Array[@action_menu.Entry] = [
        Action({
          label,
          title: label,
          icon: None,
          enabled: true,
          destructive: false,
          command: emit(ToggleEnabled(item.id)),
        }),
      ]
      if item.management is Manageable {
        entries.push(Separator)
        entries.push(
          Action({
            label: ui(locale, Uninstall),
            title: ui(locale, Uninstall),
            icon: None,
            enabled: !locked,
            destructive: true,
            command: emit(Uninstall(item)),
          }),
        )
      }
      @action_menu.dropdown(
        id,
        { label: ui(locale, ManageSkill), entries, },
        class="skill-menu-trigger skill-action",
        icon(@icons.icon_more),
      )
    },
    by=input => Repr::Repr(input).to_string(),
  )
}
