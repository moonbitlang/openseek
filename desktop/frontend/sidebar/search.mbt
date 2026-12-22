///|
fn matching_rows(
  rows : Array[@conversation.Input],
  query : String,
  body_matches : Set[@conversation.Id],
  group_matched~ : Bool = false,
) -> Array[@conversation.Input] {
  rows.filter_map(row => {
    if group_matched ||
      row.label.to_lower().contains(query) ||
      body_matches.contains(row.id()) {
      Some(row)
    } else {
      None
    }
  })
}

///|
/// Filter the unified sidebar list before applying compact project previews.
pub fn Input::filtered(self : Input) -> Input {
  let query = self.search.query().trim().to_lower().to_owned()
  if query.is_empty() {
    return self
  }
  let body_matches = self.search_state.body_matches
  let sections = self.sections.map(section => {
    let entries = section.entries.filter_map(entry => {
      let group_matched = match entry {
        @section.Project(project) =>
          project.kind is CloudProject &&
          project.label.to_lower().contains(query)
        _ => false
      }
      let conversations = matching_rows(
        entry.conversations(),
        query,
        body_matches,
        group_matched~,
      )
      match entry {
        @section.Project(project) =>
          if conversations.is_empty() {
            None
          } else {
            Some(@section.Project({ ..project, conversations, }))
          }
        @section.Conversation(_) =>
          conversations.get(0).map(row => @section.Conversation(row))
        @section.ConversationGroup(group) =>
          Some(@section.ConversationGroup({ ..group, conversations, }))
        @section.Placeholder(_) => None
      }
    })
    { ..section, entries, }
  })
  { ..self, sections, }
}

///|
fn push_results(
  results : Array[@conversation.Id],
  seen : Set[@conversation.Id],
  rows : Array[@conversation.Input],
  query : String,
  body_matches : Set[@conversation.Id],
  group_matched~ : Bool = false,
) -> Unit {
  for row in rows {
    let id = row.id()
    if row.openable &&
      !seen.contains(id) &&
      (
        group_matched ||
        row.label.to_lower().contains(query) ||
        body_matches.contains(id)
      ) {
      seen.insert(id)
      results.push(id)
    }
  }
}

///|
/// Keyboard order follows the list, visiting each session only once.
pub fn Input::search_results(self : Input) -> Array[@conversation.Id] {
  let results : Array[@conversation.Id] = []
  let query = self.search.query().trim().to_lower().to_owned()
  if query.is_empty() {
    return results
  }
  let seen : Set[@conversation.Id] = Set([])
  let body_matches = self.search_state.body_matches
  for section in self.sections {
    for entry in section.entries {
      let group_matched = match entry {
        @section.Project(project) =>
          project.kind is CloudProject &&
          project.label.to_lower().contains(query)
        _ => false
      }
      push_results(
        results,
        seen,
        entry.conversations(),
        query,
        body_matches,
        group_matched~,
      )
    }
  }
  results
}
