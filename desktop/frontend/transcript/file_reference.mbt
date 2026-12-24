///|
/// Resolve file references with the conversation's project, standalone store,
/// and checkout roots. Session artifact paths (`artifact/<name>` and legacy
/// `scratch/artifact/<rel>`) belong to the durable session; other paths belong
/// to its current checkout. The host performs the ordinary rooted file read.
pub fn file_target(
  workspace : @common.Uri?,
  checkout : @common.Uri?,
  session : String,
  archived : Bool,
  path : String,
  standalone_store? : @common.Uri,
) -> (@common.Uri, String)? {
  guard @workspace_file_ref.parse(
      @workspace_file_ref.FenceLanguage,
      path,
      closed=true,
    )
    is Some(file) else {
    return None
  }
  match file.artifact_location() {
    Some(location) => {
      guard !session.is_empty() &&
        session != "." &&
        session != ".." &&
        !session.contains("/") &&
        !session.contains("\\") else {
        return None
      }
      let (root, prefix) = match (workspace, standalone_store) {
        (Some(root), _) =>
          (root, if archived { ".openseek/archived/" } else { ".openseek/" })
        (None, Some(store_root)) =>
          (store_root, if archived { "archived/" } else { "" })
        (None, None) => return None
      }
      match location {
        SessionArtifact(name) =>
          Some((root, "\{prefix}sessions/\{session}/artifacts/\{name}"))
        LegacyScratchArtifact(relative) =>
          Some(
            (root, "\{prefix}sessions/\{session}/scratch/artifact/\{relative}"),
          )
      }
    }
    None => checkout.map(root => (root, file.normalized_path()))
  }
}
