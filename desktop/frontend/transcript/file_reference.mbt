///|
/// Resolve file references with the conversation's project and checkout roots.
/// Session artifact paths (`artifact/<name>` and legacy `scratch/artifact/<rel>`)
/// belong to the durable session; other paths belong to its current checkout.
/// The host performs the ordinary rooted file read.
pub fn file_target(
  workspace : @common.Uri?,
  checkout : @common.Uri?,
  session : String,
  archived : Bool,
  path : String,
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
    Some(SessionArtifact(name)) => {
      guard workspace is Some(root) &&
        !session.is_empty() &&
        session != "." &&
        session != ".." &&
        !session.contains("/") &&
        !session.contains("\\") else {
        return None
      }
      let store = if archived { ".openseek/archived" } else { ".openseek" }
      Some((root, "\{store}/sessions/\{session}/artifacts/\{name}"))
    }
    Some(LegacyScratchArtifact(relative)) => {
      guard workspace is Some(root) &&
        !session.is_empty() &&
        session != "." &&
        session != ".." &&
        !session.contains("/") &&
        !session.contains("\\") else {
        return None
      }
      let store = if archived { ".openseek/archived" } else { ".openseek" }
      Some((root, "\{store}/sessions/\{session}/scratch/artifact/\{relative}"))
    }
    None => checkout.map(root => (root, file.normalized_path()))
  }
}
