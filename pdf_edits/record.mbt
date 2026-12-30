///|
/// Workspace-relative directory for pending edits, shared by all sessions.
pub const Directory : String = ".openseek/agent-context/pdf-edits"

///|
/// The first JSONL line is sufficient for discovery without loading user text.
#derive(ToJson, FromJson)
pub(all) struct Header {
  pdf : String
  sha256 : String
  count : Int32
}

///|
/// Use the normalized workspace-relative path so edits survive PDF rewrites.
pub fn filename(pdf : String) -> String {
  @crypto.bytes_to_hex_string(@crypto.sha256(@utf8.encode(pdf))) + ".jsonl"
}
