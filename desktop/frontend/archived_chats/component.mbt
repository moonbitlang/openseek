///|
/// The archived page uses the shell's filter query and groups. The shell
/// resets the query on entry to Data, so each visit starts unfiltered
/// without remounting the page or clearing it during the close transition.
pub fn component(
  locale : @rabbita.Val[@i18n.Locale],
  groups : @rabbita.Val[Array[Group]],
  query : @rabbita.Val[String],
  on_query_change : @cmd.Emit[String],
  actions : Actions,
) -> @rabbita.Val[@html.Html] {
  query.view3(groups, locale, (query, groups, locale) => {
    view(locale, groups, query, on_query_change, actions)
  })
}
