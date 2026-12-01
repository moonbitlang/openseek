///|
#derive(Eq, Hash)
pub(all) enum Section {
  General
  Engine
  Account
  Devices
  Connections
  Connectors
  ArchivedChats
  SystemSettings
}

///|
#derive(Eq)
priv struct Visit {
  selected : Section
  visited : Array[Section]
}

///|
/// Each open Settings dialog owns a visit. Ordinary tab changes stay here;
/// entering a section with external work (e.g. a connector refresh) may
/// additionally schedule the command supplied by the window.
pub fn component(
  entry : Section,
  locale : @rabbita.Val[@i18n.Locale],
  narrow : @rabbita.Val[Bool],
  available : @rabbita.Val[Array[Section]],
  popup_open : @rabbita.Val[Bool],
  dismiss_popup : @cmd.Cmd,
  enter : (Section) -> @cmd.Cmd,
  panel : (Section, @cmd.Emit[Section]) -> @rabbita.Val[@html.Html],
) -> @rabbita.Val[@html.Html] {
  let (visit, select) = @rabbita.create_state_with_input(
    input=popup_open,
    init=(_, _) => (Visit::{ selected: entry, visited: [entry], }, enter(entry)),
    update=(visit, popup, section, _) => {
      let visited = if section is ArchivedChats ||
        visit.visited.contains(section) {
        visit.visited
      } else {
        [..visit.visited, section]
      }
      let cmd = enter(section)
      (
        { selected: section, visited, },
        if popup {
          @cmd.batch([dismiss_popup, cmd])
        } else {
          cmd
        },
      )
    },
  )
  let selected = visit.map2(available, (visit, sections) => {
    if sections.contains(visit.selected) {
      visit.selected
    } else {
      General
    }
  })
  let mounted = selected.map3(available, visit, (selected, sections, visit) => {
    @vector.from_array(
      sections.filter(section => {
        section == selected ||
        (section != ArchivedChats && visit.visited.contains(section))
      }),
    )
  })
  let panels = mounted.assoc_by(
    (section, _) => panel(section, select).map(html => (section, html)),
    by=section => section,
  )
  panels.view5(locale, selected, narrow, available, (
    panels,
    locale,
    selected,
    narrow,
    available,
  ) => {
    settings_page(
      select,
      locale,
      selected,
      narrow,
      available,
      Map::from_array(panels.to_array()),
    )
  })
}
