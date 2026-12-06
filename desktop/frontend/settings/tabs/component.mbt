///|
#derive(Eq, Hash)
pub(all) enum Section {
  General
  Appearance
  Engine
  Connectors
  Remote
  Data
}

///|
pub fn component(
  selected : @rabbita.Val[Section],
  locale : @rabbita.Val[@i18n.Locale],
  narrow : @rabbita.Val[Bool],
  available : @rabbita.Val[Array[Section]],
  select : @cmd.Emit[Section],
  panel : (Section) -> @rabbita.Val[@html.Html],
) -> @rabbita.Val[@html.Html] {
  let panels = available
    .map(sections => @vector.from_array(sections))
    .assoc_by((section, _) => panel(section).map(html => (section, html)), by=section =>
      section)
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
