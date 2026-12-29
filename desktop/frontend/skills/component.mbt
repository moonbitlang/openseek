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
  let selector = @select.component(
    input.map(input => Some(input.selector())),
    id="skills-library-trigger",
    class="skills-library-select",
    emit.map(library => SelectLibrary(library)),
  )
  let filter = filter_select(locale, state, emit)
  let list = list_component(localized, selector, filter, emit, native_toolbar~)
  let detail = localized.map(localized => {
    let (state, input, locale) = localized
    detail_page(locale~, state, input)
  })
  list.map2(detail, (list, detail) => (list, detail))
}

///|
fn list_component(
  localized : @rabbita.Val[(State, Input, @i18n.Locale)],
  selector : @rabbita.Val[@html.Html],
  filter : @rabbita.Val[@html.Html],
  emit : @cmd.Emit[Msg],
  native_toolbar~ : @rabbita.Val[Bool],
) -> @rabbita.Val[@html.Html] {
  let page = localized.map(localized => {
    let (state, input, locale) = localized
    (state, input, locale, state.visible_entries(input))
  })
  let installed = page.map(page => {
    let (state, input, locale, entries) = page
    @vector.from_array(
      entries.filter_map(entry => {
        guard entry is InstalledEntry(item, ..) && !(item.management is Fixed) else {
          return None
        }
        Some(installed_menu_input(locale, state, input, item))
      }),
    )
  })
  let list_menus = installed.assoc_by(
    (id, input) => {
      installed_menu("skills-library:" + id, input, emit).map2(input, (
        menu,
        input,
      ) => (input.item.id, menu))
    },
    by=input => "\{input.library}:\{input.item.id}",
  )
  page.map5(list_menus, selector, filter, native_toolbar, (
    page,
    menus,
    selector,
    filter,
    native_toolbar,
  ) => {
    let (state, input, locale, entries) = page
    list_page(
      locale~,
      state,
      input,
      emit,
      entries,
      Map::from_array(menus.to_array()),
      selector,
      filter,
      native_toolbar~,
    )
  })
}
