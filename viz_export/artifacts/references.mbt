///|
/// Collect distinct inline session views from assistant and finish messages
/// in log order. Keep the original viewer key alongside the storage location.
/// Ordinary file cards and workspace files are never bundled automatically.
pub fn inline_references(
  events : String,
  limit~ : Int32,
) -> Array[(String, @workspace_file_ref.ArtifactLocation)] {
  let refs = []
  let seen : Map[String, Unit] = Map([])
  for event in @session_log.parse_events(events).events {
    let content = match event.item() {
      Assistant(message) => message.content()
      Terminal(Finished(message)) => message
      _ => continue
    }
    for part in @workspace_file_ref.markdown_parts(content) {
      guard part is File(reference) &&
        reference.artifact &&
        reference.extension is Some("html" | "htm" | "svg") &&
        !seen.contains(reference.path) &&
        reference.artifact_location() is Some(location) else {
        continue
      }
      if refs.length() >= limit {
        return refs
      }
      seen[reference.path] = ()
      refs.push((reference.path, location))
    }
  }
  refs
}
