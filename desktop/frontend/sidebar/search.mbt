///|
fn matching_rows(
  rows : Array[@conversation.Input],
  query : String,
  body_matches : Set[@conversation.Id],
) -> Array[@conversation.Input] {
  rows.filter_map(row => {
    if row.id().source() != @conversation.CodexDraft &&
      (row.label.to_lower().contains(query) || body_matches.contains(row.id())) {
      Some(row)
    } else {
      None
    }
  })
}

///|
/// Filter only the selected list before applying its compact preview.
/// The hidden list retains its catalog and keyed component state.
pub fn Input::filtered(self : Input) -> Input {
  let query = self.search.query().trim().to_owned().to_lower()
  if query.is_empty() {
    return self
  }
  let body_matches = self.search_state.body_matches
  let sections = self
    .sections(self.mode)
    .filter_map(section => {
      let entries = section.entries.filter_map(entry => {
        match entry {
          @section.Project(project) => {
            let conversations = matching_rows(
              project.conversations,
              query,
              body_matches,
            )
            if conversations.is_empty() {
              None
            } else {
              Some(@section.Project({ ..project, conversations, }))
            }
          }
          @section.Conversation(row) =>
            matching_rows([row], query, body_matches)
            .get(0)
            .map(row => @section.Conversation(row))
          @section.Placeholder(_) => None
        }
      })
      if entries.is_empty() && section.label is Some(_) {
        None
      } else {
        Some({ ..section, entries, })
      }
    })
  match self.mode {
    ChatMode => { ..self, chat_sections: sections, }
    WorkMode => { ..self, work_sections: sections, }
  }
}

///|
fn push_results(
  results : Array[@conversation.Id],
  rows : Array[@conversation.Input],
  query : String,
  body_matches : Set[@conversation.Id],
) -> Unit {
  for row in rows {
    if row.openable &&
      (row.label.to_lower().contains(query) || body_matches.contains(row.id())) {
      results.push(row.id())
    }
  }
}

///|
/// Keyboard order is the displayed folder/row order, across all sources.
pub fn Input::search_results(self : Input) -> Array[@conversation.Id] {
  let results : Array[@conversation.Id] = []
  let query = self.search.query().trim().to_owned().to_lower()
  if query.is_empty() {
    return results
  }
  let body_matches = self.search_state.body_matches
  for section in self.sections(self.mode) {
    for entry in section.entries {
      match entry {
        @section.Project(project) =>
          push_results(results, project.conversations, query, body_matches)
        @section.Conversation(row) =>
          push_results(results, [row], query, body_matches)
        @section.Placeholder(_) => ()
      }
    }
  }
  results
}
