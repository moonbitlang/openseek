///|
/// Build the persistent Skills list and detail views. They react to Skills
/// state, library input, and locale; the shell owns native dialog visibility
/// and routes the library reads requested by the page.
pub fn component(
  input : @rabbita.Val[Input],
  state : @rabbita.Val[State],
  locale : @rabbita.Val[@i18n.Locale],
  emit : @cmd.Emit[Msg],
  native_toolbar~ : @rabbita.Val[Bool] = @rabbita.Val::constant(false),
) -> @rabbita.Val[(@html.Html, @html.Html)] {
  let localized = state.map3(input, locale, (state, input, locale) => {
    (state, input, locale)
  })
  let selector = @source_selector.component(
    input.map(input => Some(input.selector())),
    id="skills-library",
    class="skills-library-select",
    emit.map(library => SelectLibrary(library)),
  )
  let filter = filter_select(locale, state, emit)
  let list = list_component(localized, selector, filter, emit, native_toolbar~)
  let detail = detail_component(localized, emit)
  list.map2(detail, (list, detail) => (list, detail))
}

///|
fn State::visible_installed(
  state : State,
  input : Input,
  locale : @i18n.Locale,
) -> Array[InstalledMenuInput] {
  let visible : Array[InstalledMenuInput] = []
  if state.section is InstalledSkills && input.available() {
    for item in input.installed {
      guard matches(state.query, [item.name, item.description, item.source]) else {
        continue
      }
      let menu = installed_menu_input(locale, state, input, item)
      let keep = match state.filter {
        AllSkills => true
        EnabledSkills => item.enabled
        DisabledSkills => !item.enabled
        WithUpdates => menu.update is Some(_)
      }
      if keep {
        visible.push(menu)
      }
    }
  }
  visible
}

///|
fn list_component(
  localized : @rabbita.Val[(State, Input, @i18n.Locale)],
  selector : @rabbita.Val[@html.Html],
  filter : @rabbita.Val[@html.Html],
  emit : @cmd.Emit[Msg],
  native_toolbar~ : @rabbita.Val[Bool],
) -> @rabbita.Val[@html.Html] {
  let installed = localized.map(localized => {
    let (state, input, locale) = localized
    @vector.from_array(state.visible_installed(input, locale))
  })
  let list_menus = installed.assoc_by(
    (id, input) => {
      installed_menu(
        "skills-library:" + id,
        input.map(input => Some(input)),
        emit,
        class="skill-action",
      ).map2(input, (menu, input) => (input.item, menu))
    },
    by=input => "\{input.library}:\{input.item.id}",
  )
  localized.map5(list_menus, selector, filter, native_toolbar, (
    localized,
    menus,
    selector,
    filter,
    native_toolbar,
  ) => {
    let (state, input, locale) = localized
    list_page(
      locale~,
      state,
      input,
      emit,
      menus.to_array(),
      selector,
      filter,
      native_toolbar~,
    )
  })
}

///|
fn detail_component(
  localized : @rabbita.Val[(State, Input, @i18n.Locale)],
  emit : @cmd.Emit[Msg],
) -> @rabbita.Val[@html.Html] {
  let detail_input = localized.map(localized => {
    let (state, input, locale) = localized
    guard input.available() else { return None }
    let target = match state.preview_for(input.library) {
      Empty => return None
      Loading(target~, ..) | Ready(target~, ..) | Failed(target~, ..) => target
    }
    match detail_action_target(target, state, input) {
      Some(Installed(item)) =>
        Some(installed_menu_input(locale, state, input, item))
      _ => None
    }
  })
  let detail_menu = installed_menu(
    "skill-detail-menu",
    detail_input,
    emit,
    class="skill-detail-action",
  )
  localized.map2(detail_menu, (localized, menu) => {
    let (state, input, locale) = localized
    detail_page(locale~, state, input, emit, menu)
  })
}
